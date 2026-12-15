# frozen_string_literal: true

require 'simp/cli/config/items/data/cli_network_hostname'
require 'simp/cli/config/items/data/simp_options_puppet_server'
require 'rspec/its'
require_relative '../spec_helper'

describe Simp::Cli::Config::Item::SimpOptionsPuppetServer do
  before :each do
    @ci = described_class.new
  end

  describe '#validate' do
    it 'validates fqdns' do
      expect(@ci.validate('puppet')).to be true
      expect(@ci.validate('puppet.test.local')).to be true
    end

    it "doesn't validate bad fqdns" do
      expect(@ci.validate('puppet-')).to be false
    end

    it "doesn't validate the placeholder hostname" do
      expect(@ci.validate('puppet.change.me')).to be false
      expect(@ci.validate('Puppet.Change.Me.')).to be false
    end
  end

  describe '#determine_value' do
    context 'when an answers file has the placeholder but the hostname is real' do
      before(:each) do
        hostname = Simp::Cli::Config::Item::CliNetworkHostname.new
        hostname.value = 'host.test.local'
        @ci.config_items = { hostname.key => hostname }
        @ci.skip_query = true
        @ci.silent = true
        @ci.value = 'puppet.change.me'
        @input = StringIO.new("\n")
        @output = StringIO.new
        HighLine.default_instance = HighLine.new(@input, @output)
      end

      after(:each) do
        @input.close
        @output.close
        HighLine.default_instance = HighLine.new
      end

      it 'prompts with the real hostname as the default' do
        @ci.determine_value(true, false)
        expect(@ci.value).to eq 'host.test.local'
        expect(@output.string).to match(%r{Recommended value:\s+"host\.test\.local"})
      end

      it 'uses the real hostname when queries are disabled and defaults are forced' do
        @ci.determine_value(false, true)
        expect(@ci.value).to eq 'host.test.local'
      end

      it 'fails when queries are disabled' do
        expect { @ci.determine_value(false, false) }.to raise_error(
          Simp::Cli::Config::ValidationError,
          "FATAL: 'puppet.change.me' is not a valid answer for 'simp_options::puppet::server'",
        )
      end
    end
  end

  it_behaves_like 'a child of Simp::Cli::Config::Item'
end
