# frozen_string_literal: true

require_relative '../action_item'
require_relative '../data/cli_network_dhcp'
require_relative '../data/cli_network_hostname'
require_relative '../data/cli_network_interface'

module Simp; end
class Simp::Cli; end

module Simp::Cli::Config
  class Item::SetHostnameAction < ActionItem
    def initialize(puppet_env_info = DEFAULT_PUPPET_ENV_INFO)
      super
      @key               = 'hostname::conf'
      @description       = 'Set hostname'
      @category          = :system
      @die_on_apply_fail = true
      @fqdn              = nil
    end

    def apply
      @applied_status = :failed
      @fqdn = get_item('cli::network::hostname').value

      info('Updating hostname')
      if Facter::Core::Execution.which('hostnamectl')
        # Sets both the transient hostname and the static one in /etc/hostname
        success = execute("hostnamectl set-hostname #{@fqdn}")
      else
        success = execute("hostname #{@fqdn}")

        if success
          info('Updating /etc/hostname')
          begin
            File.open('/etc/hostname', 'w') { |fh| fh.puts(@fqdn) }
          rescue Errno::EACCES
            success = false
          end
        end
      end

      begin
        dhcp_item = get_item('cli::network::dhcp')
      rescue Simp::Cli::Config::MissingItemError
        # NOOP
      end

      if success && dhcp_item && (dhcp_item.value == 'dhcp')
        # restart the interface to pick up any domain changes associated
        # with the new hostname, if the interface is configured via DHCP
        interface = get_item('cli::network::interface').value
        info("Restarting #{interface} interface to update domain info")
        restart_interface(interface)

        # clear out any old networking-related facts
        Facter.clear
      end
      @applied_status = :succeeded if success
    end

    # Reconnect the NetworkManager connection that is active on +interface+,
    # which renews its DHCP lease. Only the running state changes: no
    # connection profile is created or modified. A failure only leaves the
    # domain info out of date, so it is reported as a warning.
    def restart_interface(interface)
      nmcli = Facter::Core::Execution.which('nmcli')
      # Empty when the device is unmanaged, disconnected or doesn't exist
      uuid = run_command("#{nmcli} -g GENERAL.CON-UUID device show #{interface}", true)[:stdout].strip if nmcli

      if uuid.nil? || uuid.empty?
        warn("#{interface} has no active NetworkManager connection; not restarting it")
        return
      end

      restarted = false
      Simp::Cli::Utils.show_wait_spinner do
        # nmcli waits for the activation to finish
        restarted = execute("#{nmcli} connection up uuid #{uuid}")
      end

      warn("Failed to restart #{interface}; its domain info may be out of date") unless restarted
    end

    def apply_summary
      "Setting of hostname#{' to ' + @fqdn if @fqdn} #{@applied_status}"
    end
  end
end
