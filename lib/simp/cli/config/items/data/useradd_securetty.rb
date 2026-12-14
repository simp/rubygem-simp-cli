# frozen_string_literal: true

require_relative '../list_item'

module Simp; end
class Simp::Cli; end

module Simp::Cli::Config
  class Item::UseraddSecuretty < ListItem
    def initialize(puppet_env_info = DEFAULT_PUPPET_ENV_INFO)
      super
      @key         = 'useradd::securetty'
      @description = %(A list of TTYs to write to /etc/securetty.

/etc/securetty lists the TTYs on which root may log in, but only services
whose PAM stack loads pam_securetty check it.  On EL8 and later, neither
the default PAM stacks nor the ones SIMP manages load pam_securetty, so
this list does not restrict root logins at the console.

An empty list writes an empty /etc/securetty, which denies root login on
every TTY to any service that does check the file.
)
      @allow_empty_list = true
      @warning1 = %(NOTE: An empty #{@key} writes an empty /etc/securetty.)
      @warning2 = %(      Only services that check the file deny root login on every TTY.)
    end

    def get_recommended_value
      []
    end

    # Tell the user what an empty list writes to /etc/securetty
    def validate(list)
      if (list.is_a?(Array) || list.is_a?(String)) && list.empty?
        notice("#{@warning1}\n", [:YELLOW], @warning2, [:YELLOW, :BOLD])

        # if the value is not pre-assigned, pause to give the user time
        # to read the note
        pause(:notice) if @value.nil?
      end
      super
    end

    # Console and tty* are common, and pts/* may be useful for automation
    # https://unix.stackexchange.com/questions/41840/effect-of-entries-in-etc-securetty
    def validate_item(x)
      (x =~ %r{console|^tty\S+|^pts/[0-9]+}) ? true : false
    end

    def not_valid_message
      'Invalid list of TTYs.'
    end
  end
end
