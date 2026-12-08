# frozen_string_literal: true

require 'ipaddr'
require 'shellwords'
require 'tempfile'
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
  # Configures the interface with a NetworkManager connection profile, using
  # nm::connection from pupmod-simp-nm
  class Item::ConfigureNetworkAction < ActionItem
    NM_CONNECTIONS_DIR = '/etc/NetworkManager/system-connections'
    IFCFG_DIR = '/etc/sysconfig/network-scripts'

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

      profile = active_profile(@interface)
      if profile[:type] && (profile[:type] != 'ethernet')
        error("#{@interface} is a NetworkManager '#{profile[:type]}' device. " \
              "'simp config' can only configure ethernet devices; configure it " \
              "with nmcli and re-run 'simp config' with cli::network::set_up_nic=false.", [:RED])
        return
      end

      if dhcp == 'static'
        ipaddress = get_item('cli::network::ipaddress').value
        netmask   = get_item('cli::network::netmask').value
        gateway   = get_item('cli::network::gateway').value
        ipv4      = { 'method' => 'manual', 'address1' => "#{ipaddress}/#{prefix_length(netmask)},#{gateway}" }
        manifest  = connection_manifest(profile, ipv4) + resolv_manifest
      else
        ipaddress = nil
        manifest  = connection_manifest(profile, { 'method' => 'auto' })
      end

      result = Simp::Cli::Utils.show_wait_spinner do
        apply_manifest(manifest)
      end

      # Applying the profile re-activated the interface, which renders our
      # networking facts obsolete. Clear them out, so the latest facts are
      # used, and make sure the interface came up with an address: a failed
      # activation doesn't fail 'puppet apply'.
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

    # The device type and active connection profile of +interface+, as
    # NetworkManager reports them:
    #
    # +:type+::     device type (e.g. 'ethernet'), or nil if unknown
    # +:uuid+::     UUID of the active profile, or nil if there is none
    # +:id+::       connection id (name) of the active profile
    # +:filename+:: file the active profile is stored in
    #
    # All values are nil when NetworkManager isn't running or doesn't know the
    # device.
    def active_profile(interface)
      profile = { type: nil, uuid: nil, id: nil, filename: nil }
      nmcli = Facter::Core::Execution.which('nmcli')
      return profile unless nmcli

      device = nmcli_values(nmcli, 'GENERAL.TYPE,GENERAL.CON-UUID', 'device', 'show', interface)
      profile[:type] = device[0]
      profile[:uuid] = device[1]
      return profile unless profile[:uuid]

      profile[:id] = nmcli_values(nmcli, 'connection.id', 'connection', 'show', 'uuid', profile[:uuid])[0]

      run_command("#{nmcli} -g UUID,FILENAME connection show", true)[:stdout].each_line do |line|
        uuid, filename = line.chomp.split(':', 2)
        if uuid == profile[:uuid]
          profile[:filename] = unescape_nmcli(filename)
          break
        end
      end

      profile
    end

    # Values of +fields+ from an `nmcli -g` command, one per output line, with
    # nil for an empty value
    def nmcli_values(nmcli, fields, *args)
      command = [nmcli, '-g', fields, *args].shelljoin
      run_command(command, true)[:stdout].split("\n").map do |value|
        value = unescape_nmcli(value.strip)
        value.empty? ? nil : value
      end
    end

    # nmcli's terse output escapes ':' and '\' with '\'
    def unescape_nmcli(value)
      value.to_s.gsub(%r{\\(.)}, '\1')
    end

    # The nm::connection resource for the interface, re-using the active
    # profile where it can, so the interface doesn't end up with two profiles
    # competing for it:
    #
    # - A keyfile profile is rewritten in place, keeping its file name, id and
    #   UUID.
    # - An ifcfg profile is replaced by a keyfile with the same id and UUID,
    #   and its ifcfg file is removed.
    # - Otherwise (no active profile, or one that isn't stored on disk), a
    #   keyfile named after the interface is written, and any
    #   ifcfg-<interface> file is removed.
    #
    # The profile is activated, so the new settings take effect.
    def connection_manifest(profile, ipv4)
      title = @interface
      replaces_ifcfg = @interface
      connection = {
        'id' => @interface,
        'type' => 'ethernet',
        'interface-name' => @interface
      }

      filename = profile[:filename].to_s
      if profile[:uuid] && File.dirname(filename) == NM_CONNECTIONS_DIR && filename.end_with?('.nmconnection')
        title = File.basename(filename, '.nmconnection')
        connection['id'] = profile[:id] if profile[:id]
        connection['uuid'] = profile[:uuid]
      elsif profile[:uuid] && File.dirname(filename) == IFCFG_DIR && File.basename(filename).start_with?('ifcfg-')
        replaces_ifcfg = File.basename(filename).delete_prefix('ifcfg-')
        connection['id'] = profile[:id] if profile[:id]
        connection['uuid'] = profile[:uuid]
      end

      content = {
        'connection' => connection,
        'ethernet' => {},
        'ipv4' => ipv4,
        'ipv6' => { 'method' => 'auto' }
      }

      <<~MANIFEST
        nm::connection { #{puppet_value(title)}:
          content        => #{puppet_value(content)},
          activate       => true,
          replaces_ifcfg => #{puppet_value(replaces_ifcfg)},
        }
      MANIFEST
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

    # Apply +manifest+ with 'puppet apply', from a file, so that no value in
    # it is interpreted by the shell
    def apply_manifest(manifest)
      debug("Applying:\n#{manifest}")
      Tempfile.create(['simp_config_network', '.pp']) do |file|
        file.write(manifest)
        file.close

        # NOTE: the "FACTER_ipaddress=XXX" helps puppet avoid a fatal error that
        #       occurs in the core ipaddress fact on offline systems.
        execute("FACTER_ipaddress=XXX #{@puppet_apply_cmd} #{file.path.shellescape}")
      end
    end
  end
end
