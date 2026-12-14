# frozen_string_literal: true

require 'simp/cli/config/items/data/useradd_securetty'
require 'rspec/its'
require_relative '../spec_helper'

describe Simp::Cli::Config::Item::UseraddSecuretty do
  before :each do
    @ci = described_class.new
    @ci.silent = true
  end

  describe '#recommended_value' do
    it 'returns []' do
      expect(@ci.recommended_value).to eq []
    end
  end

  describe '#description' do
    it 'describes the contents of /etc/securetty' do
      expect(@ci.description).to match %r{^A list of TTYs to write to /etc/securetty\.}
      expect(@ci.description).to match(%r{only services\nwhose PAM stack loads pam_securetty check it})
    end

    it 'does not claim that an empty list blocks root at the console' do
      expect(@ci.description).not_to include('FISMA')
      expect(@ci.description).not_to match(%r{inability to login as root via the\s+console})
    end
  end

  describe '#validate' do
    before :each do
      @ci.silent = false
      allow(@ci).to receive(:pause)
    end

    it 'notes what an empty list writes to /etc/securetty' do
      expect(@ci).to receive(:notice).with(
        "NOTE: An empty useradd::securetty writes an empty /etc/securetty.\n",
        [:YELLOW],
        '      Only services that check the file deny root login on every TTY.',
        [:YELLOW, :BOLD],
      )
      expect(@ci.validate([])).to be true
    end

    it 'does not warn about a non-empty list' do
      expect(@ci).not_to receive(:notice)
      expect(@ci.validate(['tty0'])).to be true
    end
  end

  describe '#validate_item' do
    it 'validates console' do
      expect(@ci.validate_item('console')).to be true
    end

    it 'validates any explicit tty' do
      expect(@ci.validate_item('tty0')).to be true
      expect(@ci.validate_item('tty68')).to be true
      expect(@ci.validate_item('ttyS3')).to be true
    end

    it 'validates any explicit pty (pts)' do
      expect(@ci.validate_item('pts/1')).to be true
      expect(@ci.validate_item('pts/5')).to be true
      expect(@ci.validate_item('pts/9')).to be true
    end

    it 'rejects current tty' do
      expect(@ci.validate_item('tty')).to be false
    end

    it 'rejects invalid tty' do
      expect(@ci.validate_item('oops')).to be false
    end
  end

  it_behaves_like 'a child of Simp::Cli::Config::Item'
end
