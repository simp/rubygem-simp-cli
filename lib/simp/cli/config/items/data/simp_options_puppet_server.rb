# frozen_string_literal: true

require_relative '../item'
require_relative '../../utils'

module Simp; end
class Simp::Cli; end

module Simp::Cli::Config
  class Item::SimpOptionsPuppetServer < Item
    def initialize(puppet_env_info = DEFAULT_PUPPET_ENV_INFO)
      super
      @key         = 'simp_options::puppet::server'
      @description = 'The Hostname or FQDN of the Puppet server.'
    end

    def get_os_value
      Puppet.settings.setting('server').value
    end

    # The placeholder can be left in an answers file from an earlier run, in
    # which this value was derived from cli::network::hostname.
    def validate(x)
      return false if Simp::Cli::Config::Utils.placeholder_hostname?(x)

      Simp::Cli::Config::Utils.validate_hostname(x) ||
        Simp::Cli::Config::Utils.validate_fqdn(x)
    end

    def get_recommended_value
      get_item('cli::network::hostname').value
    end
  end
end
