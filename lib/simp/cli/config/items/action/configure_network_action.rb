# frozen_string_literal: true

require 'ipaddr'
require 'shellwords'
require 'simp/cli/apply_utils'
require_relative '../action_item'
require_relative '../data/cli_network_dhcp'
require_relative '../data/cli_network_gateway'
require_relative '../data/cli_network_hostname'
require_relative '../data/cli_network_interface'
require_relative '../data/cli_network_ipaddress'
require_relative '../data/cli_network_netmask'
require_relative '../data/simp_options_dns_search'
require_relative '../data/simp_options_dns_servers'

module Simp; end
class Simp::Cli; end

module Simp::Cli::Config
  # Configures the interface with a NetworkManager keyfile profile, using
  # nm::connection from pupmod-simp-nm
  class Item::ConfigureNetworkAction < ActionItem
    NM_CONNECTIONS_DIR = '/etc/NetworkManager/system-connections'
    IFCFG_DIR = '/etc/sysconfig/network-scripts'
    UUID_REGEX = %r{\h{8}-\h{4}-\h{4}-\h{4}-\h{12}}.freeze

    # A NetworkManager connection profile
    Profile = Struct.new(:uuid, :id, :filename, :interface_name, :master, :slave_type, :mac_address,
                         :ipv6_method, :ipv6_addresses, :ipv6_gateway, keyword_init: true) do
      # Stored in a keyfile that NetworkManager reads from disk
      def keyfile?
        File.dirname(filename.to_s) == NM_CONNECTIONS_DIR
      end

      # Stored in an ifcfg file
      def ifcfg?
        File.dirname(filename.to_s) == IFCFG_DIR && File.basename(filename).start_with?('ifcfg-')
      end

      # Stored on disk (not only in /run)
      def persistent?
        keyfile? || ifcfg?
      end

      # A port of a bond, bridge or team
      def port?
        !master.to_s.empty? || !slave_type.to_s.empty?
      end
    end

    def initialize(puppet_env_info = DEFAULT_PUPPET_ENV_INFO)
      super
      @key               = 'network::conf'
      @description       = 'Configure a network interface'
      @die_on_apply_fail = true
      @interface         = nil
      @category          = :system
    end

    def apply
      @applied_status = :failed

      dhcp       = get_item('cli::network::dhcp').value
      @interface = get_item('cli::network::interface').value

      device = nm_device(@interface)
      return unless supported_device?(device)

      if dhcp == 'static'
        ipaddress = get_item('cli::network::ipaddress').value
        netmask   = get_item('cli::network::netmask').value
        gateway   = get_item('cli::network::gateway').value
        ipv4      = { 'method' => 'manual', 'address1' => "#{ipaddress}/#{prefix_length(netmask)},#{gateway}" }.merge(dns_settings)
      else
        ipaddress = nil
        ipv4      = { 'method' => 'auto' }
      end

      begin
        plan = connection_plan(device, ipv4)
      rescue SystemCallError => e
        error("Failed to read the NetworkManager profile of #{@interface}: #{e.message}", [:RED])
        return
      end
      manifest = connection_manifest(plan)
      manifest += "#{resolv_manifest}Nm::Connection[#{puppet_value(plan[:title])}] -> Class['resolv']\n" if ipaddress

      result = Simp::Cli::Utils.show_wait_spinner do
        apply_manifest(manifest)
      end

      # Applying the profile re-activated the interface, which renders our
      # networking facts obsolete. Clear them out, so the latest facts are
      # used, and make sure the interface came up with the address.
      Facter.clear
      actual_ipaddress = Facter.value("ipaddress_#{@interface}")
      if actual_ipaddress.nil? || actual_ipaddress.empty?
        error("Failed to obtain IP address for #{@interface}#{' from DHCP' unless ipaddress}", [:RED])
        result = false
      elsif ipaddress && (actual_ipaddress != ipaddress)
        error("#{@interface} has IP address #{actual_ipaddress}, not #{ipaddress}", [:RED])
        result = false
      end

      @applied_status = :succeeded if result
    end

    def apply_summary
      "Configuration of #{@interface || 'a'} network interface #{@applied_status}"
    end

    # What NetworkManager knows about +interface+ and the profiles that can
    # be activated on it, or nil when NetworkManager isn't running or doesn't
    # know the device:
    #
    # +:type+::     device type, e.g. 'ethernet'
    # +:active+::   the Profile active on the device, or nil
    # +:profiles+:: Hash of UUID to Profile of every profile that can be
    #               activated on the device, the active one included
    # +:ids+::      Hash of UUID to id of every profile on the host
    def nm_device(interface)
      nmcli = Facter::Core::Execution.which('nmcli')
      return nil unless nmcli

      fields = nmcli_fields(nmcli, 'GENERAL.TYPE,GENERAL.CON-UUID,CONNECTIONS.AVAILABLE-CONNECTIONS', 'device', 'show', interface)
      return nil if fields.empty?

      type        = fields.find { |name, _| name == 'GENERAL.TYPE' }&.last
      active_uuid = fields.find { |name, _| name == 'GENERAL.CON-UUID' }&.last.to_s
      uuids = fields.select { |name, _| name.start_with?('CONNECTIONS.AVAILABLE-CONNECTIONS') }
                    .map { |_, value| value[UUID_REGEX] }
      uuids << active_uuid unless active_uuid.empty?
      uuids = uuids.compact.uniq

      # One listing of every profile gives the ids and files
      ids = {}
      filenames = {}
      run_command("#{nmcli} -t -f UUID,NAME,FILENAME connection show", true)[:stdout].each_line do |line|
        uuid, id, filename = split_nmcli_line(line.chomp)
        next unless uuid&.match?(UUID_REGEX)

        ids[uuid] = id
        filenames[uuid] = filename
      end

      profiles = profile_details(nmcli, uuids).each_with_object({}) do |profile, hash|
        profile.id = ids[profile.uuid]
        profile.filename = filenames[profile.uuid]
        hash[profile.uuid] = profile
      end

      { type: type, active: profiles[active_uuid], profiles: profiles, ids: ids }
    end

    # The settings simp config needs from each of the +uuids+ profiles, from
    # a single nmcli call
    def profile_details(nmcli, uuids)
      return [] if uuids.empty?

      fields = 'connection.uuid,connection.interface-name,connection.master,connection.slave-type,' \
               '802-3-ethernet.mac-address,ipv6.method,ipv6.addresses,ipv6.gateway'
      selectors = uuids.flat_map { |uuid| ['uuid', uuid] }

      profiles = []
      nmcli_fields(nmcli, fields, 'connection', 'show', *selectors).each do |name, value|
        profiles << Profile.new(uuid: value) if name == 'connection.uuid'
        next if profiles.empty?

        profile = profiles.last
        case name
        when 'connection.interface-name' then profile.interface_name = value
        when 'connection.master' then profile.master = value
        when 'connection.slave-type' then profile.slave_type = value
        when '802-3-ethernet.mac-address' then profile.mac_address = value
        when 'ipv6.method' then profile.ipv6_method = value
        when 'ipv6.addresses' then profile.ipv6_addresses = value.split(%r{\s*,\s*}).reject(&:empty?)
        when 'ipv6.gateway' then profile.ipv6_gateway = value
        end
      end
      profiles
    end

    # [name, value] pairs from `nmcli -t -f <fields> ...` output, which prints
    # each field as 'name:value' on its own line, without escaping the value
    def nmcli_fields(nmcli, fields, *args)
      command = [nmcli, '-t', '-f', fields, *args].shelljoin
      run_command(command, true)[:stdout].each_line.map { |line| line.chomp.split(':', 2) }.select { |pair| pair.size == 2 }
    end

    # Splits a line of nmcli's terse, multi-column output on ':', removing the
    # '\' it escapes ':' and '\' with
    def split_nmcli_line(line)
      fields = [+'']
      escaped = false
      line.each_char do |char|
        if escaped
          fields.last << char
          escaped = false
        elsif char == '\\'
          escaped = true
        elsif char == ':'
          fields << +''
        else
          fields.last << char
        end
      end
      fields
    end

    # Refuses devices simp config can't configure
    def supported_device?(device)
      return true if device.nil?

      if device[:type] != 'ethernet'
        error("#{@interface} is a NetworkManager '#{device[:type]}' device. " \
              "'simp config' can only configure ethernet devices; configure it " \
              "with nmcli and re-run 'simp config' with cli::network::set_up_nic=false.", [:RED])
        return false
      end

      if device[:active]&.port?
        error("#{@interface} is a port of #{device[:active].master}. 'simp config' can't configure " \
              'it without taking it out of its controller; configure the controller with nmcli and ' \
              "re-run 'simp config' with cli::network::set_up_nic=false.", [:RED])
        return false
      end

      true
    end

    # Decides which profile to write and which profiles to remove, so the
    # interface ends up with one profile:
    #
    # - An active keyfile profile is rewritten with only its IPv4 settings
    #   changed, and bound to the interface by name if it isn't bound by name
    #   or MAC address. A keyfile without the .nmconnection extension moves to
    #   one with it.
    # - An active ifcfg profile is replaced by a keyfile with the same id and
    #   UUID, carrying its IPv6 settings over.
    # - Otherwise a keyfile named after the interface is written, carrying
    #   over the IPv6 settings of the active profile, if there is one. Without
    #   one, IPv6 is left to the kernel ('ignore').
    #
    # Every other persistent profile bound to the interface (by name or MAC
    # address) is removed. When NetworkManager isn't running, that is every
    # ifcfg file for the interface.
    #
    # Returns a Hash with the +:title+ and +:content+ of the nm::connection,
    # the +:id+ to activate, and the files to +:remove+.
    def connection_plan(device, ipv4)
      active = device && device[:active]
      source = active if active&.persistent?

      if source&.keyfile?
        title   = File.basename(source.filename, '.nmconnection')
        id      = source.id
        content = read_keyfile(source.filename)
        content['ipv4'] = (content['ipv4'] || {}).reject { |key, _| ipv4_key_replaced?(key, ipv4) }.merge(ipv4)
        # A profile bound to neither a name nor a MAC address could come up on
        # another device
        connection = content['connection'] ||= {}
        if connection['interface-name'].to_s.empty? && content.dig('ethernet', 'mac-address').to_s.empty?
          connection['interface-name'] = keyfile_escape(@interface)
        end
      else
        title = @interface
        id = source&.id || unused_id(device)
        connection = { 'id' => keyfile_escape(id) }
        connection['uuid'] = source.uuid if source
        connection['type'] = 'ethernet'
        connection['interface-name'] = keyfile_escape(@interface)
        content = {
          'connection' => connection,
          'ethernet' => {},
          'ipv4' => ipv4,
          'ipv6' => ipv6_settings(active)
        }
      end

      target = File.join(NM_CONNECTIONS_DIR, "#{title}.nmconnection")
      { title: title, id: id, content: content, remove: (competing_files(device) - [target]).sort }
    end

    # Whether an existing ipv4 +key+ is replaced by the new +ipv4+ settings
    def ipv4_key_replaced?(key, ipv4)
      ipv4.key?(key) || ['addresses', 'gateway'].include?(key) || key.match?(%r{\Aaddress\d+\z})
    end

    # IPv6 settings for a new keyfile: those of +profile+, or 'ignore'
    def ipv6_settings(profile)
      method = profile&.ipv6_method.to_s
      return { 'method' => 'ignore' } if method.empty?

      settings = { 'method' => method }
      if method == 'manual'
        profile.ipv6_addresses.to_a.each_with_index { |address, i| settings["address#{i + 1}"] = address }
        settings['gateway'] = profile.ipv6_gateway unless profile.ipv6_gateway.to_s.empty?
      end
      settings
    end

    # The interface name as the id of a new profile, unless another profile
    # that stays has that id
    def unused_id(device)
      return @interface unless device

      removed = competing_files(device)
      taken = device[:ids].reject { |uuid, _| removed.include?(device[:profiles][uuid]&.filename) }.values
      taken.include?(@interface) ? "simp-#{@interface}" : @interface
    end

    # Files of the persistent profiles bound to the interface
    def competing_files(device)
      unless device
        return Dir.glob(File.join(IFCFG_DIR, 'ifcfg-*')).select do |file|
          File.readlines(file).any? { |line| line.match?(%r{\A\s*DEVICE=(["']?)#{Regexp.escape(@interface)}\1\s*\z}) }
        rescue SystemCallError
          false
        end
      end

      bound = device[:profiles].values.select do |profile|
        profile.persistent? && (profile == device[:active] ||
          profile.interface_name == @interface || !profile.mac_address.to_s.empty?)
      end
      bound.map(&:filename)
    end

    # The sections and settings of a keyfile, as written in the file, so they
    # are written back unchanged (including their escaping)
    def read_keyfile(path)
      content = {}
      section = nil
      File.readlines(path, chomp: true).each do |line|
        next if line.strip.empty? || line.lstrip.start_with?('#')

        if (match = line.strip.match(%r{\A\[(.+)\]\z}))
          section = content[match[1]] ||= {}
        elsif section && (match = line.match(%r{\A\s*([^=]*[^=\s])\s*=\s*(.*)\z}))
          section[match[1]] = match[2]
        end
      end
      content
    end

    # A string escaped as a keyfile value
    def keyfile_escape(value)
      value.to_s.gsub(%r{[\\\n\t\r]}, '\\' => '\\\\', "\n" => '\\n', "\t" => '\\t', "\r" => '\\r').sub(%r{\A }, '\\s')
    end

    # DNS settings for a static profile, so NetworkManager writes the same
    # resolv.conf as the resolv class
    def dns_settings
      hostname    = get_item('cli::network::hostname').value
      dns_servers = Array(get_item('simp_options::dns::servers').value)
      dns_search  = Array(get_item('simp_options::dns::search').value)

      servers = dns_servers.select { |server| IPAddr.new(server).ipv4? rescue false } # rubocop:disable Style/RescueModifier
      search  = (dns_search + [hostname.split('.')[1..].join('.')]).reject(&:empty?).uniq.sort

      settings = {}
      settings['dns'] = "#{servers.join(';')};" unless servers.empty?
      settings['dns-search'] = "#{search.map { |domain| keyfile_escape(domain) }.join(';')};" unless search.empty?
      settings
    end

    def connection_manifest(plan)
      manifest = <<~MANIFEST
        nm::connection { #{puppet_value(plan[:title])}:
          content       => #{puppet_value(plan[:content])},
          connection_id => #{puppet_value(plan[:id])},
          activate      => true,
        }
      MANIFEST

      keyfile = File.join(NM_CONNECTIONS_DIR, "#{plan[:title]}.nmconnection")
      plan[:remove].each do |file|
        manifest += <<~MANIFEST
          file { #{puppet_value(file)}:
            ensure  => absent,
            require => File[#{puppet_value(keyfile)}],
            notify  => Exec['nmcli conn reload'],
          }
        MANIFEST
      end
      manifest
    end

    def resolv_manifest
      hostname    = get_item('cli::network::hostname').value
      dns_search  = get_item('simp_options::dns::search').value
      dns_servers = get_item('simp_options::dns::servers').value

      <<~MANIFEST
        class { 'resolv':
          resolv_domain  => #{puppet_value(hostname.split('.')[1..].join('.'))},
          servers        => #{puppet_value(Array(dns_servers))},
          search         => #{puppet_value(Array(dns_search))},
          named_autoconf => false,
        }
      MANIFEST
    end

    # A Ruby String, Array or Hash as a Puppet literal
    def puppet_value(value)
      case value
      when Hash
        return '{}' if value.empty?

        "{ #{value.map { |k, v| "#{puppet_value(k)} => #{puppet_value(v)}" }.join(', ')} }"
      when Array
        "[#{value.map { |v| puppet_value(v) }.join(', ')}]"
      else
        "'#{value.to_s.gsub(%r{['\\]}) { |c| "\\#{c}" }}'"
      end
    end

    # The prefix length of a dotted-quad +netmask+
    def prefix_length(netmask)
      IPAddr.new(netmask).to_i.to_s(2).count('1')
    end

    # Applies +manifest+ with --detailed-exitcodes, so a failed resource
    # fails the step, and reports the errors
    def apply_manifest(manifest)
      Simp::Cli::ApplyUtils.apply_manifest_with_spawn(
        manifest,
        {
          env: @puppet_env_info[:puppet_env],
          puppet_config: @puppet_apply_config,
          detailed_exitcodes: true,
          # Helps puppet avoid a fatal error that occurs in the core
          # ipaddress fact on offline systems
          env_vars: { 'FACTER_ipaddress' => 'XXX' },
          title: "Configuring #{@interface}"
        },
        logger,
      )
      true
    rescue Simp::Cli::ProcessingError => e
      error(e.message, [:RED])
      false
    end
  end
end
