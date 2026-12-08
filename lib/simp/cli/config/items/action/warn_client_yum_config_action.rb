# frozen_string_literal: true

require_relative '../action_item'

module Simp; end
class Simp::Cli; end

module Simp::Cli::Config
  class Item::WarnClientYumConfigAction < ActionItem
    def initialize(puppet_env_info = DEFAULT_PUPPET_ENV_INFO)
      super
      @key             = 'yum::repositories::client::config::check'
      @description     = 'Check YUM configuration for SIMP clients'
      @category        = :sanity_check
      @warning_message = <<~DOC
        Unable to verify YUM configuration for SIMP clients.
        Please manually verify prior to kickstarting SIMP clients.

        See https://forge.puppet.com/modules/puppetlabs/yumrepo_core for
        a description of the yumrepo resource type for YUM repositories.
      DOC

      @warning_message_brief = 'Your SIMP client YUM configuration requires manual verification'
    end

    def apply
      @applied_status = :deferred
      warn("\nIMPORTANT: #{@warning_message}".yellow)
      pause(:warn)
    end

    def apply_summary
      extra = if @applied_status == :deferred
                ":\n    #{@warning_message_brief}"
              else
                ''
              end
      "Checking YUM configuration for SIMP clients #{@applied_status}" + extra
    end
  end
end
