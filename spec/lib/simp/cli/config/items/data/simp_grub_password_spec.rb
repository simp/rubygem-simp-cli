# frozen_string_literal: true

require 'simp/cli/config/items/data/simp_grub_admin'
require 'simp/cli/config/items/data/simp_grub_password'
require_relative '../spec_helper'
require 'fileutils'
require 'tmpdir'
require 'test_utils/string_io'

describe Simp::Cli::Config::Item::SimpGrubPassword do
  before :each do
    @ci = described_class.new
    @ci.silent = true
  end

  describe '#encrypt' do
    let(:encrypt_exe) { '/usr/bin/grub2-mkpasswd-pbkdf2' }

    context 'when grub2-mkpasswd-pbkdf2 exists' do
      it 'encrypts the GRUB password' do
        expect(File).to receive(:exist?).with(encrypt_exe).and_return(true)
        cmd = "#{encrypt_exe} <<EOM\nfoo\nfoo\nEOM"
        encrypted_pw = 'grub.pbkdf2.sha512.10000.6221758C701AAB3A966FF164AF9DEDA009AF3EF9C8409D612467D67A11E59D2223CD2403497319F08C9A37CAEA59B3126E266A4B8DF96691429D0FC919CCBC37.D3DD42C6340D8CEDC71290E4BDE26EF1EFF064DDA10F650E17253B63BA673159E173D82B28FA89C99BEE81C0A34F84FF3EA08BC56CCF79632AC49FD2FD3F59A6'
        result = "PBKDF2 hash of your password is #{encrypted_pw}"
        expect(@ci).to receive(:`).with(cmd).and_return(result)
        crypted_pw = @ci.encrypt('foo')
        expect(crypted_pw).to eq encrypted_pw
      end
    end

    context 'when grub2-mkpasswd-pbkdf2 does not exist' do
      it 'fails to encrypt grub_passwords' do
        expect(File).to receive(:exist?).with(encrypt_exe).and_return(false)
        expect { @ci.encrypt('foo') }.to raise_error(Simp::Cli::ProcessingError,
                                                     "Failed to encrypt GRUB password: #{encrypt_exe} does not exist")
      end
    end
  end

  describe '#validate' do
    context 'password has not been preassigned' do
      it 'validates valid password' do
        expect(@ci.validate('a!S@d3F$g5H^j&k')).to be true
      end

      it "doesn't validate empty passwords" do
        expect(@ci.validate('')).to be false
      end
    end

    context 'password has been preassigned' do
      it 'validates an encrypted password' do
        encrypted_pw = 'grub.pbkdf2.sha512.10000.D0CCB6553D29D3C25284D4FB8967ABF87E69ABD415F3E71668B7ADAD81FCBF47471C3CC45E48203754AD79A76BDBA07392124EAA53FE837CEE99CFE45E7881B0.939C311509D96842FD8E1CA2EE8F24E91084619730A7A1EDC7E76D00955DEA3B3BB78CD8B7A54FEAAE37FE5C79A108AF2BF6FCD1A5EEABDED3ABABBA3FC0398A'

        @ci.value = encrypted_pw
        expect(@ci.validate(encrypted_pw)).to be true
      end

      it "doesn't validate an unencrypted password" do
        @ci.value = 'a!S@d3F$g5H^j&k'
        expect(@ci.validate('a!S@d3F$g5H^j&k')).to be false
      end
    end
  end

  describe 'an existing password in user.cfg' do
    let(:tmpdir) { Dir.mktmpdir }
    let(:user_cfg) { File.join(tmpdir, 'user.cfg') }
    let(:existing_hash) { 'grub.pbkdf2.sha512.10000.ABCD.1234' }
    let(:content) { "GRUB2_PASSWORD=#{existing_hash}\n" }
    let(:new_hash) { 'grub.pbkdf2.sha512.10000.4321.DCBA' }

    before :each do
      @input = TestUtils::StringIO.new
      @output = StringIO.new
      HighLine.default_instance = HighLine.new(@input, @output)
      File.binwrite(user_cfg, content) if content
      allow(@ci).to receive_messages(user_cfg_path: user_cfg, encrypt: new_hash)
    end

    after :each do
      HighLine.default_instance = HighLine.new
      FileUtils.remove_entry(tmpdir)
    end

    def answer(*lines)
      @input << lines.map { |line| "#{line}\n" }.join
      @input.rewind
    end

    shared_examples 'no existing password' do
      it 'generates a password by default, without offering to keep one' do
        answer('', '')
        @ci.determine_value(true, false)
        expect(@ci.value).to eq new_hash
        expect(@output.string).not_to include('Keep the existing')
        expect(@output.string).to include('Auto-generate the GRUB password?')
      end

      it 'has no noninteractive default' do
        expect { @ci.determine_value(false, true) }.to raise_error(
          Simp::Cli::Config::ValidationError, "FATAL: No valid answer found for 'simp_grub::password'"
        )
      end
    end

    it 'is kept by default' do
      answer('')
      @ci.determine_value(true, false)
      expect(@ci.value).to eq existing_hash
      expect(@output.string).to include("already set in #{user_cfg}")
      expect(@output.string).not_to include('Auto-generate')
      expect(File.read(user_cfg)).to eq content
    end

    it 'can be replaced by a generated password' do
      answer('no', '', '')
      @ci.determine_value(true, false)
      expect(@ci.value).to eq new_hash
      expect(@output.string).to include('A new password will replace it')
      expect(File.read(user_cfg)).to eq content
    end

    it 'can be replaced by an entered password' do
      password = 'iTXA8O6yC=DMotMGP!eHd7IGI'
      answer('no', 'no', password, password)
      @ci.determine_value(true, false)
      expect(@ci).to have_received(:encrypt).with(password)
      expect(@ci.value).to eq new_hash
    end

    [true, false].each do |allow_queries|
      it "is kept without asking when defaults are forced (queries allowed: #{allow_queries})" do
        @ci.determine_value(allow_queries, true)
        expect(@ci.value).to eq existing_hash
        expect(@output.string).to be_empty
      end
    end

    it 'does not override a pre-assigned hash' do
      @ci.value = new_hash
      @ci.determine_value(true, true)
      expect(@ci.value).to eq new_hash
    end

    context 'when simp_grub::admin is root' do
      before :each do
        admin = Simp::Cli::Config::Item::SimpGrubAdmin.new
        admin.value = 'root'
        @ci.config_items = { admin.key => admin }
      end

      it 'is kept by default' do
        answer('')
        @ci.determine_value(true, false)
        expect(@ci.value).to eq existing_hash
      end
    end

    context 'when simp_grub::admin is another user' do
      before :each do
        admin = Simp::Cli::Config::Item::SimpGrubAdmin.new
        admin.value = 'grubadmin'
        @ci.config_items = { admin.key => admin }
      end

      it_behaves_like 'no existing password'
    end

    context 'when the value is quoted and the file has other lines and invalid UTF-8' do
      let(:content) { "# \xFF\nGRUB2_PASSWORD=old\nGRUB2_PASSWORD=\"#{existing_hash}\"\nfoo=bar\n" }

      it 'is kept by default' do
        answer('')
        @ci.determine_value(true, false)
        expect(@ci.value).to eq existing_hash
      end
    end

    context 'when user.cfg does not exist' do
      let(:content) { nil }

      it_behaves_like 'no existing password'
    end

    {
      'no GRUB2_PASSWORD' => "foo=bar\n",
      'a commented-out password' => "#GRUB2_PASSWORD=grub.pbkdf2.sha512.10000.AB.12\n",
      'an empty password' => "GRUB2_PASSWORD=\n",
      'an unrecognized value' => "GRUB2_PASSWORD=plaintext\n"
    }.each do |desc, text|
      context "when user.cfg has #{desc}" do
        let(:content) { text }

        it_behaves_like 'no existing password'
      end
    end

    context 'when user.cfg cannot be read' do
      before :each do
        allow(File).to receive(:read).and_call_original
        allow(File).to receive(:read).with(user_cfg).and_raise(Errno::EACCES, user_cfg)
      end

      it_behaves_like 'no existing password'

      it 'logs a warning' do
        expect(@ci).to receive(:warn).with(anything, anything, %r{Could not check for an existing GRUB password: .*#{user_cfg}}, anything)
        answer('', '')
        @ci.determine_value(true, false)
      end
    end
  end

  describe '#user_cfg_path' do
    [
      ['BIOS',                false, '/etc/grub2.cfg',     '../boot/grub2/grub.cfg',           '/boot/grub2/user.cfg'],
      ['UEFI on EL8',         true,  '/etc/grub2-efi.cfg', '../boot/efi/EFI/redhat/grub.cfg',  '/boot/efi/EFI/redhat/user.cfg'],
      ['UEFI on EL9',         true,  '/etc/grub2-efi.cfg', '../boot/grub2/grub.cfg',           '/boot/grub2/user.cfg'],
      ['BIOS without a link', false, '/etc/grub2.cfg',     nil,                                '/boot/grub2/user.cfg'],
    ].each do |desc, efi, link, target, expected|
      it "is #{expected} with #{desc}" do
        allow(File).to receive(:directory?).with('/sys/firmware/efi').and_return(efi)
        allow(File).to receive(:symlink?).with(link).and_return(!target.nil?)
        allow(File).to receive(:readlink).with(link).and_return(target)
        expect(@ci.send(:user_cfg_path)).to eq expected
      end
    end
  end

  it_behaves_like 'a child of Simp::Cli::Config::Item'
end
