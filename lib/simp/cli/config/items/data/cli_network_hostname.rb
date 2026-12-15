# frozen_string_literal: true

require_relative '../item'
require_relative '../../utils'

module Simp; end
class Simp::Cli; end

module Simp::Cli::Config
  class Item::CliNetworkHostname < Item
    # Hostname the SIMP ISO kickstarts give a newly installed system. It must
    # be replaced, so it is neither accepted nor recommended.
    PLACEHOLDER_HOSTNAME = 'puppet.change.me'

    def initialize(puppet_env_info = DEFAULT_PUPPET_ENV_INFO)
      super
      @key         = 'cli::network::hostname'
      @description = 'The Fully Qualified Domain Name (FQDN) of the system.

This *MUST* contain a domain. Simple hostnames are not allowed.'
      @data_type   = :cli_params
      @fact        = 'fqdn'
    end

    def validate(x)
      Simp::Cli::Config::Utils.validate_fqdn(x) && !placeholder?(x)
    end

    def not_valid_message
      "Enter the server's real FQDN, including its domain. " \
        "The placeholder '#{PLACEHOLDER_HOSTNAME}' is not accepted."
    end

    # Returns nil, i.e. no default, when no valid hostname can be found
    def get_recommended_value
      # FIXME: The 'fqdn' fact used for the os_value is not very sophisticated.
      # Specifically, it doesn't tell us the network hostname associated
      # with a DHCP-retrieved IP address. We attempt to get that information
      # here, so we can present the user with a better recommended value.
      # NOTE: `hostname -A` can return a list of hostnames.  Since we have
      # have no way of determining the most appropriate list entry, we
      # iterate through the hostnames provided to find the first one that
      # validates.
      network_hostname = nil
      `hostname -A 2>/dev/null`.split.each do |hostname|
        if validate(hostname)
          network_hostname = hostname
          break
        end
      end

      network_hostname ||= os_value if validate(os_value)

      network_hostname
    end

    private

    # DNS names are case-insensitive and may end with the root '.'
    def placeholder?(hostname)
      hostname.downcase.chomp('.') == PLACEHOLDER_HOSTNAME
    end
  end
end
