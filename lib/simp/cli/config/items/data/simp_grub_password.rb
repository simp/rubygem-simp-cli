# frozen_string_literal: true

require_relative '../password_item'

module Simp; end
class Simp::Cli; end

module Simp::Cli::Config
  class Item::SimpGrubPassword < PasswordItem
    def initialize(puppet_env_info = DEFAULT_PUPPET_ENV_INFO)
      super
      @key           = 'simp_grub::password'
      @description   = <<~EOM.strip
        The password to access GRUB.

        The value entered is used to set the GRUB password and to generate a hash
        stored in #{@key}.
      EOM
      @password_name = 'GRUB'
      @data_type     = :server_hiera
    end

    # Use the existing GRUB password, if there is one, instead of requiring a
    # new one
    def default_value_noninteractive
      return super unless existing_password_hash

      notice("Using the GRUB password already set in #{user_cfg_path}", [:CYAN])
      existing_password_hash
    end

    # Offer to keep the existing GRUB password before asking for a new one
    def query_ask
      if existing_password_hash
        logger.say "A GRUB password is already set in #{user_cfg_path}, by the OS installer or grub2-setpassword."
        logger.say 'A new password will replace it at the GRUB prompt.'
        return existing_password_hash if agree('Keep the existing GRUB password? ') { |q| q.default = 'yes' }
      end

      super
    end

    def query_prompt
      # make it clear we are asking for the password, not the hash
      'GRUB password'
    end

    def validate(string)
      if @value.nil?
        # we should be dealing with an unencrypted password
        !string.to_s.strip.empty? && super
      else
        # The grub2 password hash has been pre-assigned.
        (string =~ %r{^(grub\.pbkdf2.*)}) ? true : false
      end
    end

    def encrypt(string)
      encrypt_exe = '/usr/bin/grub2-mkpasswd-pbkdf2'
      if File.exist?(encrypt_exe)
        `#{encrypt_exe} <<EOM\n#{string}\n#{string}\nEOM`.split.last
      else
        msg = "Failed to encrypt GRUB password: #{encrypt_exe} does not exist"
        raise Simp::Cli::ProcessingError, msg
      end
    end

    private

    # @return [String, nil] hash of the GRUB password in user.cfg, or nil if
    #   there isn't one that can be used for simp_grub::admin
    def existing_password_hash
      return @existing_password_hash if defined?(@existing_password_hash)

      # user.cfg only sets the password of the GRUB 'root' user
      admin = @config_items['simp_grub::admin']&.value || 'root'
      @existing_password_hash = (admin == 'root') ? read_user_cfg_password : nil
    end

    def read_user_cfg_password
      content = File.read(user_cfg_path).scrub
      value = content.scan(%r{^\s*GRUB2_PASSWORD=(.*)$}).flatten.last.to_s.strip.delete(%q('"))
      value if value.match?(%r{\Agrub\.pbkdf2\.\S+\z})
    rescue Errno::ENOENT
      nil
    rescue SystemCallError => e
      warn('WARNING: ', [:YELLOW, :BOLD], "Could not check for an existing GRUB password: #{e.message}", [:YELLOW])
      nil
    end

    # GRUB loads user.cfg from the directory of the grub.cfg it uses. That is
    # /boot/grub2, except on EL8 with UEFI. This matches how the simp_grub
    # module finds it.
    def user_cfg_path
      link = File.directory?('/sys/firmware/efi') ? '/etc/grub2-efi.cfg' : '/etc/grub2.cfg'
      # Read the link instead of resolving it, since its target may not exist
      grub_cfg = File.symlink?(link) ? File.expand_path(File.readlink(link), '/etc') : '/boot/grub2/grub.cfg'
      File.join(File.dirname(grub_cfg), 'user.cfg')
    end
  end
end
