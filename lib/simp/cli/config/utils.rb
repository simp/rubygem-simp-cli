# frozen_string_literal: true

require 'simp/cli/errors'

module Simp; end
class Simp::Cli; end
module Simp::Cli::Config; end

class Simp::Cli::Config::Utils
  ###################################################################
  # Let's be DRY.  Before adding methods to this file, first see if
  # Simp::Cli::Utils has what you need.
  ###################################################################

  SHA512_CRYPT_UNSUPPORTED_MSG = "This system's crypt(3) does not support SHA-512 password hashes"

  # Hostname the SIMP ISO kickstarts give a newly installed system. It must be
  # replaced with the server's real FQDN.
  PLACEHOLDER_HOSTNAME = 'puppet.change.me'

  # LDAP Distinguished Name grammar (RFC 4514), used by validate_ldap_dn.
  #
  # * Attribute types are names (case-insensitive) or numeric OIDs.
  # * A value is non-empty. `"`, `+`, `,`, `;`, `<`, `=`, `>` and `\` must be
  #   escaped with a backslash (or written as `\XX` hex pairs), as must a
  #   leading `#` or space and a trailing space. `=` isn't special in RFC 4514,
  #   but an unescaped one almost always means a missing comma.
  # * Control characters (including CR, LF and tab) are never allowed.
  # * Multi-valued RDNs are joined with `+`; spaces around the `,` between
  #   RDNs are accepted.
  LDAP_DN_ATTR      = %r{(?:[A-Za-z][A-Za-z0-9-]*|\d+(?:\.\d+)*)}.freeze
  LDAP_DN_ESCAPE    = %r{\\(?:[ "\#+,;<=>\\]|\h\h)}.freeze
  LDAP_DN_PLAIN     = %r{[^\p{Cntrl} "+,;<=>\\]}.freeze
  LDAP_DN_VALUE     = %r{(?:#{LDAP_DN_ESCAPE}|(?!\#)#{LDAP_DN_PLAIN})(?:(?:#{LDAP_DN_ESCAPE}|#{LDAP_DN_PLAIN}| )*(?:#{LDAP_DN_ESCAPE}|#{LDAP_DN_PLAIN}))?}.freeze
  LDAP_DN_RDN       = %r{#{LDAP_DN_ATTR}=#{LDAP_DN_VALUE}(?:\+#{LDAP_DN_ATTR}=#{LDAP_DN_VALUE})*}.freeze
  LDAP_DN_REGEX     = %r{\A#{LDAP_DN_RDN}(?: *, *#{LDAP_DN_RDN})*\z}.freeze

  # A Hiera interpolation such as %{hiera('simp_options::ldap::base_dn')}
  HIERA_INTERPOLATION_REGEX = %r{%\{[^{}\p{Cntrl}]+\}}.freeze

  class << self
    def validate_domain(domain)
      # From Simplib::Domain custom type from pupmod-simp-simplib
      #
      # Complies with TLD restrictions from Section 2 of RFC 3696:
      #
      #  * only ASCII alpha + numbers + hyphens are allowed
      #  * labels can't begin or end with hyphens
      #  * TLDs cannot be all-numeric
      #  * TLDs must be able to end with a period
      #  * A DNS label may be no more than 63 octets long
      #
      regex = %r{^(?i-mx:(?=^.{1,253}\z)((?!-)[a-z0-9-]{1,63}(?<!-)\.)*(?!-|\d+$)([a-z0-9-]{1,63})(?<!-)\.?)\z}
      ((domain =~ regex) ? true : false)
    end

    def validate_fqdn(fqdn)
      # Variation on Simplib::Hostname custom type from pupmod-simp-simplib
      #
      # since we need to make sure we have a domain part on our FQDN
      regex = %r{^(?ix-m:
                (([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9-]*[a-zA-Z0-9])\.)+
                ([A-Za-z0-9]{2}|[A-Za-z0-9][A-Za-z0-9-]*[A-Za-z0-9])\.?
              )$}
      ((fqdn =~ regex) ? true : false)
    end

    # Whether hostname is PLACEHOLDER_HOSTNAME. DNS names are case-insensitive
    # and may end with the root '.'.
    def placeholder_hostname?(hostname)
      hostname.to_s.downcase.chomp('.') == PLACEHOLDER_HOSTNAME
    end

    # Validate an LDAP Distinguished Name against LDAP_DN_REGEX.
    def validate_ldap_dn(dn)
      dn.is_a?(String) && LDAP_DN_REGEX.match?(dn)
    end

    # Validate an LDAP DN whose first RDN is `cn=...` (e.g. a bind DN).
    #
    # A whole RDN may be a Hiera interpolation, as in SIMP's recommended
    # values (`cn=hostAuth,ou=Hosts,%{hiera('simp_options::ldap::base_dn')}`).
    # Each interpolation is replaced with a placeholder RDN before the DN
    # is validated, so it can't hide a malformed DN around it.
    def validate_ldap_cn_dn(dn)
      return false unless dn.is_a?(String)

      resolved = dn.gsub(HIERA_INTERPOLATION_REGEX, 'dc=interpolated')
      resolved.match?(%r{\Acn=}i) && validate_ldap_dn(resolved)
    end

    def validate_ip(ip)
      return false unless ip.respond_to?(:=~)

      # using the native 'resolv' class in order to minimize non-EL rubygems
      # snarfed from:
      # http://stackoverflow.com/questions/3634998/how-do-i-check-whether-a-value-in-a-string-is-an-ip-address
      require 'resolv'
      ((ip =~ Resolv::IPv4::Regex) || (ip =~ Resolv::IPv6::Regex)) ? true : false
    end

    def validate_hostname(hostname)
      return false unless hostname.respond_to?(:=~)

      # based on:
      #   http://stackoverflow.com/questions/2532053/validate-a-hostname-string
      #
      # nicer solution that only works on ruby1.9+:
      #   ( hostname =~  %r{\A(?!-)[a-z0-9-]{1,63}(?<!-)\Z} ) ? true : false
      #
      # ruby1.8-safe version:
      ((hostname =~ %r{\A[a-z0-9-]{1,63}\Z}) ? true : false) &&
        ((hostname =~ %r{^-|-$}) ? false : true)
    end

    def validate_netmask(x)
      return false unless x.respond_to?(:=~)

      # a brute-force regexp that validates all possible valid netmasks
      nums = '(128|192|224|240|248|252|254)'
      znums = '(0|128|192|224|240|248|252|254)'
      regex = %r{^((#{nums}\.0\.0\.0)|(255\.#{znums}\.0\.0)|(255\.255\.#{znums}\.0)|(255\.255\.255\.#{znums})|(255\.255\.255\.255))$}i
      # to_s: x may be a non-String read from YAML (the old `x =~ regex`
      # simply answered false for those)
      x.to_s.match?(regex)
    end

    def validate_hiera_lookup(x)
      %r@%\{.+\}@.match?(x.to_s.strip) || false
    end

    def encrypt_password_sha512(password, salt = rand(36**8).to_s(36))
      # crypt(3) without SHA-512 support either fails, which Ruby raises as
      # Errno::EINVAL, or (e.g., on Ubuntu 26.04) silently returns a DES hash
      # for a "$6$" salt
      hash = begin
        password.crypt("$6$#{salt}")
      rescue SystemCallError
        nil
      end
      raise Simp::Cli::ProcessingError, SHA512_CRYPT_UNSUPPORTED_MSG unless hash && validate_password_sha512(hash)

      hash
    end

    # @return [Boolean] whether encrypt_password_sha512 works on this system
    def sha512_crypt_supported?
      encrypt_password_sha512('x', 'probe')
      true
    rescue Simp::Cli::ProcessingError
      false
    end

    def validate_password_sha512(x)
      !x.match(%r{^\$6\$(rounds=[1-9][0-9]+\$)?[./0-9A-Za-z]{1,16}\$[./0-9A-Za-z]{86}$}).nil?
    end

    # pure-ruby openldap hash generator
    def encrypt_openldap_hash(string, salt = nil)
      require 'digest/sha1'
      require 'base64'

      require 'securerandom'

      salt ||= SecureRandom.random_bytes(4)
      salt.force_encoding('UTF-8') if salt.encoding.name == 'ASCII-8BIT'

      digest = Digest::SHA1.digest(string + salt)

      # NOTE: Digest::SHA1.digest in Ruby 1.9+ returns a String encoding in
      #       ASCII-8BIT, whereas all other Strings in play are UTF-8
      digest.force_encoding('UTF-8') if digest.encoding.name == 'ASCII-8BIT'

      '{SSHA}' + Base64.encode64(digest + salt).chomp
    end

    def validate_openldap_hash(x)
      (x =~ %r@\{SSHA\}[A-Za-z0-9=+/]+@) ? true : false
    end

    # Check the supplied password against the given hash.
    # return true upon match
    def check_openldap_password(password, ssha)
      require 'base64'
      decoded = Base64.decode64(ssha.gsub(%r{^{SSHA}}, ''))
      decoded[0..19]
      salt = decoded[20..]
      encrypt_openldap_hash(password, salt) == ssha
    end

    def validate_username(username)
      # https://unix.stackexchange.com/questions/157426/what-is-the-regex-to-validate-linux-users
      !username.match(%r{^[a-z_]([a-z0-9_-]{0,31}|[a-z0-9_-]{0,30}\$)$}).nil?
    end
  end
end
