# frozen_string_literal: true

require 'simp/cli/utils'
require 'rspec/its'
require 'spec_helper'
require 'tmpdir'

describe Simp::Cli::Utils do
  describe '.show_wait_spinner' do
    it 'returns result of block' do
      result = described_class.show_wait_spinner do
        sleep 1
        'block result'
      end
      expect(result).to eq('block result')
    end

    it 'kills spinning thread when block raises' do
      base_num_threads = Thread.list.count { |thread| thread.status == 'run' }
      error = nil
      begin
        described_class.show_wait_spinner do
          sleep 1
          raise 'something bad happened in block'
        end
      rescue RuntimeError => e
        error = e.message
      end

      expect(error).to eq('something bad happened in block')

      # This **ASSUMES** we don't have parallel tests enabled...
      current_num_threads = Thread.list.count { |thread| thread.status == 'run' }
      expect(current_num_threads).to eq(base_num_threads)
    end
  end

  describe '.validate_password' do
    it 'validates good passwords' do
      expect { described_class.validate_password 'A=V3ry=Go0d=P@ssw0r!' }
        .not_to raise_error
    end

    it 'raises an PasswordError on short passwords' do
      expect { described_class.validate_password 'a@1X' }.to raise_error(Simp::Cli::PasswordError)
    end

    it 'raises an PasswordError on simple passwords' do
      expect { described_class.validate_password 'aaaaaaaaaaaaaaa' }.to raise_error(Simp::Cli::PasswordError)
    end
  end

  describe '.validate_password_with_cracklib' do
    it 'validates good passwords' do
      expect { described_class.validate_password 'A=V3ry=Go0d=P@ssw0r!' }
        .not_to raise_error
    end

    it 'raises an PasswordError on short passwords' do
      expect { described_class.validate_password 'a@1X' }.to raise_error(Simp::Cli::PasswordError)
    end

    it 'raises an PasswordError on simple passwords' do
      expect { described_class.validate_password '012345678901234' }.to raise_error(Simp::Cli::PasswordError)
    end
  end

  describe '.generate_password' do
    let(:default_chars) do
      (('a'..'z').to_a + ('A'..'Z').to_a + ('0'..'9').to_a).map do |x|
        Regexp.escape(x)
      end
    end

    let(:safe_special_chars) do
      ['@', '%', '-', '_', '+', '=', '~'].map do |x|
        Regexp.escape(x)
      end
    end

    let(:unsafe_special_chars) do
      ((' '..'/').to_a + ('['..'`').to_a + ('{'..'~').to_a).map { |x|
        Regexp.escape(x)
      } - safe_special_chars
    end

    context 'with defaults' do
      it 'returns a password of the default length' do
        expect(described_class.generate_password.size).to \
          eq Simp::Cli::Utils::DEFAULT_PASSWORD_LENGTH
      end

      it 'returns a password with default and safe special characters' do
        result = described_class.generate_password
        expect(result).to match(%r{(#{default_chars.join('|')})})
        expect(result).to match(%r{(#{safe_special_chars.join('|')})})
        expect(result).not_to match(%r{(#{unsafe_special_chars.join('|')})})
      end

      it 'returns a password that does not start/end with a special char' do
        expect(described_class.generate_password).not_to match(%r{^[@%\-_+=~]|[@%\-_+=~]$})
      end
    end

    context 'with custom settings that validate' do
      it 'returns a password of the specified length' do
        expect(described_class.generate_password(73).size).to eq 73
      end

      it 'returns a password that contains all special characters if complexity is 2' do
        result = described_class.generate_password(32, 2)
        expect(result.length).to be(32)
        expect(result).to match(%r{(#{default_chars.join('|')})})
        expect(result).to match(%r{(#{unsafe_special_chars.join('|')})})
      end
    end

    # these cases require validation to be turned off
    context 'with custom settings that do not validate' do
      it 'returns a password that contains no special chars if complexity is 0' do
        result = described_class.generate_password(32, 0, false, 10, false)
        expect(result).to match(%r{(#{default_chars.join('|')})})
        expect(result).not_to match(%r{(#{safe_special_chars.join('|')})})
        expect(result).not_to match(%r{(#{unsafe_special_chars.join('|')})})
      end

      it 'returns a password that only contains "safe" special chars if complexity is 1 and complex_only is true' do
        result = described_class.generate_password(32, 1, true, 10, false)
        expect(result.length).to be(32)
        expect(result).not_to match(%r{(#{default_chars.join('|')})})
        expect(result).to match(%r{(#{safe_special_chars.join('|')})})
        expect(result).not_to match(%r{(#{unsafe_special_chars.join('|')})})
      end

      it 'returns a password that only contains all special chars if complexity is 2 and complex_only is true' do
        result = described_class.generate_password(32, 2, true, 10, false)
        expect(result.length).to be(32)
        expect(result).not_to match(%r{(#{default_chars.join('|')})})
        expect(result).to match(%r{(#{unsafe_special_chars.join('|')})})
      end
    end

    context 'with SecureRandom' do
      let(:alnum) { ('a'..'z').to_a + ('A'..'Z').to_a + ('0'..'9').to_a }
      let(:safe) { ['@', '%', '-', '_', '+', '=', '~'] }

      it 'chooses every character with SecureRandom, not Kernel#rand' do
        expect(SecureRandom).to receive(:random_number).at_least(32).times.and_call_original

        srand(1)
        first = described_class.generate_password(32, 1, false, 10, false)
        srand(1)
        second = described_class.generate_password(32, 1, false, 10, false)
        expect(first).not_to eq second
      end

      it 'can choose the last character of each character list' do
        allow(SecureRandom).to receive(:random_number) { |n| n - 1 }

        expect(described_class.generate_password(8, 0, false, 10, false)).to eq '9' * 8
        expect(described_class.generate_password(8, 1, true, 10, false)).to eq '~' * 8
        expect(described_class.generate_password(8, 2, true, 10, false)).to eq '~' * 8
        expect(described_class.generate_password(8, 1, false, 10, false)).to eq "9#{'~' * 6}9"
      end

      it 'can choose every allowed character' do
        seen = Array.new(200) { described_class.generate_password(32, 1, false, 10, false) }.join.chars.uniq
        expect(seen).to match_array(alnum + safe)
      end

      it 'does not alternate character classes in a fixed pattern' do
        patterns = Array.new(20) do
          described_class.generate_password(32, 1, false, 10, false).chars.map { |c| safe.include?(c) }
        end
        expect(patterns.uniq.size).to be > 1
      end

      [3, 4, 32].each do |length|
        it "always includes both classes, alphanumeric at both ends, with length #{length}" do
          50.times do
            result = described_class.generate_password(length, 1, false, 10, false)
            expect(result.length).to eq length
            expect(alnum).to include(result[0], result[-1])
            expect(result.chars.any? { |c| safe.include?(c) }).to be true
          end
        end
      end

      it 'returns an alphanumeric password when too short for both classes' do
        [0, 1, 2].each do |length|
          result = described_class.generate_password(length, 1, false, 0, false)
          expect(result.length).to eq length
          expect(result.chars - alnum).to be_empty
        end
      end
    end

    context 'errors' do
      it 'fails when password generation times out' do
        allow(Timeout).to receive(:timeout).with(20).and_raise(
          Timeout::Error, 'Timeout'
        )

        expect { described_class.generate_password(8, 2, true, 20, true) }
          .to raise_error(Simp::Cli::PasswordError,
                          'Failed to generate password in allotted time')
      end
    end
  end

  describe '.yes_or_no' do
    before :each do
      @input = StringIO.new
      @output = StringIO.new
      HighLine.default_instance = HighLine.new(@input, @output)
    end

    after :each do
      @input.close
      @output.close
      HighLine.default_instance = HighLine.new
    end

    it "when default_yes=true, prompts, accepts default of 'yes' and " \
       'returns true' do
      @input << "\n"
      @input.rewind

      expect(described_class.yes_or_no('Remove backups', true))
        .to be true

      expect(@output.string.uncolor).to eq '> Remove backups: |yes| '
    end

    it "when default_yes=false, prompts, accepts default of 'no' and " \
       'returns false' do
      @input << "\n"
      @input.rewind
      expect(described_class.yes_or_no('Remove backups', false))
        .to be false

      expect(@output.string.uncolor).to eq '> Remove backups: |no| '
    end

    ['yes', 'YES', 'y', 'Y'].each do |response|
      it "accepts '#{response}' and returns true" do
        @input << "#{response}\n"
        @input.rewind
        expect(described_class.yes_or_no('Remove backups', false))
          .to be true
      end
    end

    ['no', 'NO', 'n', 'N'].each do |response|
      it "accepts '#{response}' and returns false" do
        @input << "#{response}\n"
        @input.rewind
        expect(described_class.yes_or_no('Remove backups', false))
          .to be false
      end
    end

    it 're-prompts user when user does not enter a string that begins ' \
       'with Y, y, N, or n' do
      @input << "oops\n"
      @input << "I\n"
      @input << "can't\n"
      @input << "type!\n"
      @input << "yes\n"
      @input.rewind
      expect(described_class.yes_or_no('Remove backups', false))
        .to be true
    end
  end
end
