# frozen_string_literal: true

require 'simp/cli/config/items/data/cli_network_hostname'
require 'rspec/its'
require_relative '../spec_helper'

describe Simp::Cli::Config::Item::CliNetworkHostname do
  before :each do
    @ci = described_class.new
  end

  describe '#get_recommended_value' do
    it 'returns valid hostname when only one is found by hostname -A' do
      allow(@ci).to receive(:`).with('hostname -A 2>/dev/null').and_return("host.test.local\n")
      expect(@ci.get_recommended_value).to eq 'host.test.local'
    end

    it 'returns first valid hostname when more than one is found by hostname -A' do
      allow(@ci).to receive(:`).with('hostname -A 2>/dev/null').and_return("host.test.local host2.test.local\n")
      expect(@ci.get_recommended_value).to eq 'host.test.local'
    end

    it 'returns valid hostname from fqdn fact when hostname -A is empty' do
      allow(@ci).to receive(:`).with('hostname -A 2>/dev/null').and_return('')
      allow(Facter).to receive(:value).with('fqdn').and_return('host.test.local')
      expect(@ci.get_recommended_value).to eq 'host.test.local'
    end

    it 'skips the placeholder hostname in hostname -A output' do
      allow(@ci).to receive(:`).with('hostname -A 2>/dev/null').and_return("puppet.change.me host.test.local\n")
      expect(@ci.get_recommended_value).to eq 'host.test.local'
    end

    it 'returns nil when fqdn fact returns nil' do
      allow(@ci).to receive(:`).with('hostname -A 2>/dev/null').and_return('')
      allow(Facter).to receive(:value).with('fqdn').and_return(nil)
      expect(@ci.get_recommended_value).to be_nil
    end

    it 'returns nil when fqdn fact returns an invalid value' do
      allow(@ci).to receive(:`).with('hostname -A 2>/dev/null').and_return('')
      allow(Facter).to receive(:value).with('fqdn').and_return('localhost')
      expect(@ci.get_recommended_value).to be_nil
    end

    it 'returns nil when only the placeholder hostname is found' do
      allow(@ci).to receive(:`).with('hostname -A 2>/dev/null').and_return("puppet.change.me\n")
      allow(Facter).to receive(:value).with('fqdn').and_return('puppet.change.me')
      expect(@ci.get_recommended_value).to be_nil
    end
  end

  describe '#validate' do
    it 'validates fqdns' do
      expect(@ci.validate('puppet.test.local')).to be true
      expect(@ci.validate('puppet2.change.me')).to be true
    end

    it "doesn't validate bad fqdns" do
      expect(@ci.validate('.puppet')).to be false
      expect(@ci.validate('puppet-')).to be false
    end

    it "doesn't validate the placeholder hostname" do
      expect(@ci.validate('puppet.change.me')).to be false
      expect(@ci.validate('Puppet.Change.Me')).to be false
      expect(@ci.validate('puppet.change.me.')).to be false
    end
  end

  describe '#determine_value' do
    context 'when the system still has the placeholder hostname' do
      before(:each) do
        allow(@ci).to receive(:`).with('hostname -A 2>/dev/null').and_return("puppet.change.me\n")
        allow(Facter).to receive(:value).with('fqdn').and_return('puppet.change.me')
        @input = StringIO.new("\npuppet.change.me\nhost.test.local\n")
        @output = StringIO.new
        HighLine.default_instance = HighLine.new(@input, @output)
      end

      after(:each) do
        @input.close
        @output.close
        HighLine.default_instance = HighLine.new
      end

      [false, true].each do |force_defaults|
        it "asks until a real FQDN is entered when force_defaults is #{force_defaults}" do
          @ci.determine_value(true, force_defaults)
          expect(@ci.value).to eq 'host.test.local'
          expect(@output.string).not_to include('Recommended value')
          # once for Enter and once for the placeholder
          expect(@output.string.scan("Enter the server's real FQDN").size).to eq 2
        end
      end

      it 'fails when queries are disabled and defaults are forced' do
        expect { @ci.determine_value(false, true) }.to raise_error(
          Simp::Cli::Config::ValidationError,
          "FATAL: No valid answer found for 'cli::network::hostname'",
        )
      end

      it 'fails when queries are disabled and the placeholder is preset' do
        @ci.value = 'puppet.change.me'
        expect { @ci.determine_value(false, false) }.to raise_error(
          Simp::Cli::Config::ValidationError,
          "FATAL: 'puppet.change.me' is not a valid answer for 'cli::network::hostname'",
        )
      end
    end
  end

  it_behaves_like 'a child of Simp::Cli::Config::Item'
end
