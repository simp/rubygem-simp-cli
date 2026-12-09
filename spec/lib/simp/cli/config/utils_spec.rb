# frozen_string_literal: true

require 'simp/cli/config/utils'
require 'rspec/its'
require 'spec_helper'

describe Simp::Cli::Config::Utils do
  describe '.validate_domain' do
    it 'validates good domains' do
      expect(described_class.validate_domain('test.com')).to be true
      expect(described_class.validate_domain('test')).to be true
      expect(described_class.validate_domain('t')).to be true
      expect(described_class.validate_domain('0.t-t.0.t')).to be true
      expect(described_class.validate_domain('0-0')).to be true
      expect(described_class.validate_domain('0-0.0-0.0-0')).to be true
      expect(described_class.validate_domain('0f')).to be true
      expect(described_class.validate_domain('f0')).to be true
      expect(described_class.validate_domain('test.00f')).to be true
      expect(described_class.validate_domain('t.')).to be true
      expect(described_class.validate_domain('test.com.')).to be true
    end

    it "doesn't validate bad domains" do
      expect(described_class.validate_domain('-test')).to be false
      expect(described_class.validate_domain('test-')).to be false
      expect(described_class.validate_domain('test-.test')).to be false
      expect(described_class.validate_domain('test.-test')).to be false
      expect(described_class.validate_domain('0')).to be false
      expect(described_class.validate_domain('0212')).to be false
      expect(described_class.validate_domain('test.0')).to be false
      expect(described_class.validate_domain('t.t.t.t.0')).to be false
      expect(described_class.validate_domain('an-extremely-long-dns-label-that-is-just-over-63-characters-long.test')).to be false
      expect(described_class.validate_domain('test.an-extremely-long-dns-label-that-is-just-over-63-characters-long')).to be false
      expect(described_class.validate_domain('test.an-extremely-long-dns-label-that-is-just-over-63-characters-long.test')).to be false
      expect(described_class.validate_domain('an-extremely-long-dns-label-that-is-just-over-63-characters-long.')).to be false
      expect(described_class.validate_domain('.')).to be false
    end
  end

  describe '.validate_ldap_dn' do
    it 'validates DNs regardless of attribute case or type' do
      [
        'dc=example,dc=com',
        'DC=example,DC=com',
        'o=Example',
        'ou=People, dc=example,dc=com',
        'cn=Doe\\, John,ou=People,dc=example,dc=com',
        'cn=a+uid=b,dc=example,dc=com',
        '2.5.4.3=a,dc=example',
        'cn=Some Name,dc=example',
        'cn=\\#1,dc=example',
        'cn=\\3Cx\\3E,dc=example',
      ].each do |dn|
        expect(described_class.validate_ldap_dn(dn)).to be(true), dn
      end
    end

    it "doesn't validate malformed DNs" do
      [
        'dc=',
        '=example',
        'dc=example,',
        'dc=example,,dc=com',
        'example.com',
        "x\ndc=example",
        "dc=example\n",
        "dc=example\r",
        'dc=example,dc=com ',
        'dc= example',
        'dc=example;dc=com',
        'dc=example dc=com',
        'dc=#zz,dc=com',
        'cn=a<b,dc=example',
        nil,
        false,
      ].each do |dn|
        expect(described_class.validate_ldap_dn(dn)).to be(false), dn.inspect
      end
    end
  end

  describe '.validate_ldap_cn_dn' do
    it 'validates DNs that start with a cn= RDN' do
      expect(described_class.validate_ldap_cn_dn('cn=hostAuth,ou=Hosts,dc=example,dc=com')).to be true
      expect(described_class.validate_ldap_cn_dn('CN=hostAuth,OU=Hosts,DC=example,DC=com')).to be true
    end

    it 'validates a Hiera interpolation in an RDN position' do
      expect(described_class.validate_ldap_cn_dn("cn=hostAuth,ou=Hosts,%{hiera('simp_options::ldap::base_dn')}")).to be true
    end

    it "doesn't validate other or malformed DNs" do
      [
        'dc=example,dc=com',
        'cn=a,garbage',
        'cn=a,,',
        'cn=a, ',
        'cn= ,dc=example',
        "cn=%{hiera('x')}",
        "%{hiera('simp_options::ldap::base_dn')}",
        nil,
      ].each do |dn|
        expect(described_class.validate_ldap_cn_dn(dn)).to be(false), dn.inspect
      end
    end
  end

  describe '.validate_fqdn' do
    it 'validates good FQDNs' do
      expect(described_class.validate_fqdn('simp.dev')).to be true
      expect(described_class.validate_fqdn('si-mp.dev')).to be true

      # oddly enough, ending with a '.' is actually valid
      expect(described_class.validate_fqdn('simp.dev.')).to be true

      # RFC 1123 permits hostname labels to start with digits (overriding RFC 952)
      expect(described_class.validate_fqdn('0simp.dev')).to be true

      # complex domain from an AWS host
      expect(described_class.validate_fqdn('xyz-w-puppet.qrst-a1-b2')).to be true

      # long multi-part domain
      expect(described_class.validate_fqdn('xyz.w.puppet.qrst.a1.b2.')).to be true
    end

    it "doesn't validate bad FQDNs" do
      expect(described_class.validate_fqdn('localhost')).to be false
      expect(described_class.validate_fqdn('a')).to be false
      expect(described_class.validate_fqdn('my_domain.com')).to be false
      expect(described_class.validate_fqdn('0.0.0')).to be false
      expect(described_class.validate_fqdn('0.0.0.0')).to be false
      expect(described_class.validate_fqdn('1.2.3.4')).to be false
      expect(described_class.validate_fqdn('.simp.dev')).to be false
      expect(described_class.validate_fqdn('-simp.dev')).to be false
      expect(described_class.validate_fqdn('simp.dev-')).to be false
    end
  end

  describe '.validate_ip' do
    it 'validates good IPs' do
      expect(described_class.validate_ip('192.168.1.1')).to be true
    end

    it "doesn't validate bad IPS" do
      expect(described_class.validate_ip(0)).to            be false
      expect(described_class.validate_ip(false)).to        be false
      expect(described_class.validate_ip(nil)).to          be false
      expect(described_class.validate_ip('zombo.com')).to  be false
      expect(described_class.validate_ip('1.2.3')).to      be false
      expect(described_class.validate_ip('1.2.3.999')).to  be false
      expect(described_class.validate_ip('8.8.8.8.')).to   be false
      expect(described_class.validate_ip('1.2.3.4.5')).to  be false
      expect(described_class.validate_ip('1.2.3.4/24')).to be false
    end
  end

  describe '.validate_hostname' do
    it 'validates good hostnames' do
      expect(described_class.validate_hostname('log')).to        be true
      expect(described_class.validate_hostname('log-server')).to be true

      # RFC 1123 permits hostname labels to start with digits (overriding RFC 952)
      expect(described_class.validate_hostname('0log')).to be true
    end

    it "doesn't validate bad hostnames" do
      expect(described_class.validate_hostname('log-')).to be false
      expect(described_class.validate_hostname('log.')).to be false
      expect(described_class.validate_hostname('-log')).to be false

      # longer than 63 chars
      expect(described_class.validate_hostname('log0234567891234567890223456789323456789423456789523456789623459')).to be false
    end
  end

  describe '.validate_hiera_lookup' do
    it 'validates correct hiera lookup syntax' do
      expect(described_class.validate_hiera_lookup("%{hiera('puppet::ca')}")).to be true
      expect(described_class.validate_hiera_lookup('%{::domain}')).to be true
    end

    it 'rejects incorrect hiera lookup syntax' do
      expect(described_class.validate_hiera_lookup("%[hiera('puppet::ca')]")).to be false
      expect(described_class.validate_hiera_lookup('')).to    be false
      expect(described_class.validate_hiera_lookup('foo')).to be false
      expect(described_class.validate_hiera_lookup(nil)).to be false
    end
  end

  describe '.encrypt_password_sha512' do
    it 'encrypts a known password and salt to the correct SHA-512 password hash' do
      skip "this system's crypt(3) does not support SHA-512" unless SHA512_CRYPT_SUPPORTED

      expect(described_class.encrypt_password_sha512('foo', 'somesalt')).to eq '$6$somesalt$xK8qDo8XIAgPi.kqwyaXRXvyb6kUTZGisSL7HFiC4pQ7OEvk70x9v9P8dKjWsUni6qJT44R7rbx3YDQBT6ho50'
    end

    it 'fails when crypt(3) returns something other than a SHA-512 hash' do
      password = +'foo'
      allow(password).to receive(:crypt).and_return('$6/iozuRTIzwY')

      expect { described_class.encrypt_password_sha512(password, 'somesalt') }.to raise_error(Simp::Cli::ProcessingError, %r{does not support SHA-512})
    end

    it 'fails when crypt(3) rejects the SHA-512 salt' do
      password = +'foo'
      allow(password).to receive(:crypt).and_raise(Errno::EINVAL, 'crypt')

      expect { described_class.encrypt_password_sha512(password, 'somesalt') }.to raise_error(Simp::Cli::ProcessingError, %r{does not support SHA-512})
    end
  end

  describe '.sha512_crypt_supported?' do
    it 'is true when encrypt_password_sha512 succeeds' do
      allow(described_class).to receive(:encrypt_password_sha512).and_return('$6$probe$' + ('x' * 86))
      expect(described_class.sha512_crypt_supported?).to be true
    end

    it 'is false when encrypt_password_sha512 fails' do
      allow(described_class).to receive(:encrypt_password_sha512).and_raise(Simp::Cli::ProcessingError, 'nope')
      expect(described_class.sha512_crypt_supported?).to be false
    end
  end

  describe '.validate_password_sha512' do
    it 'validates a correct SHA-512 password hash' do
      expect(described_class.validate_password_sha512('$6$somesalt$xK8qDo8XIAgPi.kqwyaXRXvyb6kUTZGisSL7HFiC4pQ7OEvk70x9v9P8dKjWsUni6qJT44R7rbx3YDQBT6ho50')).to be true
    end

    it 'fails to validate a MD5 password hash' do
      expect(described_class.validate_password_sha512('$1$somesalt$AvTfS5Nt2nHGq9KNvsZIW/')).to be false
    end
  end

  describe '.encrypt_openldap_hash' do
    it 'encrypts a known password and salt to the correct SHA-1 password hash' do
      expect(described_class.encrypt_openldap_hash('foo', "\xef\xb2\x2e\xac")).to eq '{SSHA}zxOLQEdncCJTMObl5s+y1N/Ydh3vsi6s'
    end

    it 'takes the default salt from SecureRandom' do
      expect(SecureRandom).to receive(:random_bytes).with(4).and_return((+"\xef\xb2\x2e\xac").b)
      expect(described_class.encrypt_openldap_hash('foo')).to eq '{SSHA}zxOLQEdncCJTMObl5s+y1N/Ydh3vsi6s'
    end

    it 'generates a hash that check_openldap_password accepts' do
      hash = described_class.encrypt_openldap_hash('foo')
      expect(described_class.check_openldap_password('foo', hash)).to be true
      expect(described_class.check_openldap_password('bar', hash)).to be false
    end
  end

  describe '.validate_openldap_hash' do
    it 'validates OpenLDAP-format SHA-1 algorithm (FIPS 160-1) password hash' do
      expect(described_class.validate_openldap_hash('{SSHA}Y6x92VpatHf9G6yMiktUYTrA/3SxUFm')).to be true
    end

    it 'fails to validate OpenLDAP-format MD5 algorithm password hash' do
      expect(described_class.validate_openldap_hash('{CRYPT}Y6x92VpatHf9G6yMiktUYTrA/3SxUFm')).to be false
    end
  end

  describe '.check_openldap_password' do
    it 'validates a valid password against an OpenLDAP-format SHA-1 hash' do
      expect(described_class.check_openldap_password('foo',
                                                     '{SSHA}zxOLQEdncCJTMObl5s+y1N/Ydh3vsi6s')).to be true
    end

    it 'fails to validate an invalid password against an OpenLDAP-format SHA-1 hash' do
      expect(described_class.check_openldap_password('bar',
                                                     '{SSHA}zxOLQEdncCJTMObl5s+y1N/Ydh3vsi6s')).to be false
    end
  end

  describe '#validate_username' do
    it 'validates valid usernames' do
      expect(described_class.validate_username('admin')).to be true
      expect(described_class.validate_username('user_admin1')).to be true
      expect(described_class.validate_username('user3-special')).to be true
      expect(described_class.validate_username('_admin$')).to be true
    end

    it "doesn't validate invalid usernames" do
      expect(described_class.validate_username('1admin')).to be false
      expect(described_class.validate_username('Admin')).to be false
      expect(described_class.validate_username('this_is_longer_than_32_characters')).to be false
    end
  end
end
