# frozen_string_literal: true

require 'simp/cli/commands/bootstrap'

describe 'Simp::Cli::Command::Bootstrap' do
  let(:files_dir) { File.join(__dir__, 'files') }

  before(:each) do
    @bootstrap = Simp::Cli::Commands::Bootstrap.new
  end

  describe '#run' do
    context 'help' do
      it 'prints help message' do
        options_help = <<~EOM
          OPTIONS:
              -k, --kill_agent                 Ignore agent_catalog_run_lockfile
                                               status and force kill active puppet
                                               agents at the beginning of bootstrap.
              -r, --[no-]remove_ssldir         Remove the existing puppet ssldir.
                                               If unspecified, user will be prompted
                                               for action to take.
              -t, --[no-]track                 Enables/disables the tracker.
                                               Default is enabled.
              -u, --unsafe                     Run bootstrap in 'unsafe' mode.
                                               Interrupts are NOT captured and ignored,
                                               which may result in a corrupt system.
                                               Useful for debugging.
                                               Default is SAFE.
              -w MIN,                          Number of minutes to wait for the
                  --puppetserver-wait-minutes  puppetserver to start.
                                               Default is 5 minutes.
              -v, --[no-]verbose               Enables/disables verbose mode. Prints out
                                               verbose information.
              -h, --help                       Print out this message.
        EOM
        expected_regex = Regexp.new(Regexp.escape(options_help.strip))
        expect { @bootstrap.run(['-h']) }.to output(expected_regex).to_stdout
      end
    end

    context 'invalid options' do
      it 'fails unless --puppetserver-wait-minutes argument is > 0' do
        expect { @bootstrap.run(['--puppetserver-wait-minutes', '0']) }.to raise_error(%r{Invalid puppetserver wait minutes})
        expect { @bootstrap.run(['-w', '-1']) }.to raise_error(%r{Invalid puppetserver wait minutes})
      end

      it 'fails unless --puppetserver-wait-minutes argument parses to a number' do
        expect { @bootstrap.run(['--puppetserver-wait-minutes', 'oops']) }.to raise_error(OptionParser::InvalidArgument)
      end
    end
  end

  describe '#validate_host_sanity' do
    it 'succeeds if the system is sane' do
      expect(@bootstrap).to receive(:get_hostname).and_return('foo.bar.baz')
      expect { @bootstrap.send(:validate_host_sanity) }.not_to raise_error
    end

    it 'fails if the system does not have a FQDN' do
      # Override the fail method so that we can snag the message that is sent
      allow(@bootstrap).to receive(:fail) do |message, _options = '', _console_prefix = ''|
        message
      end

      expect(@bootstrap).to receive(:get_hostname).and_return('foo')
      expect(@bootstrap.send(:validate_host_sanity)).to include('fully qualified hostname')
    end
  end

  describe Simp::Cli::Commands::Bootstrap::AgentRun do
    {
      0 => { successful: true,  catalog_failed: false },
      2 => { successful: true,  catalog_failed: false },
      1 => { successful: false, catalog_failed: true },
      4 => { successful: false, catalog_failed: false },
      6 => { successful: false, catalog_failed: false },
      nil => { successful: false, catalog_failed: true }
    }.each do |exitstatus, expected|
      it "reports exit code #{exitstatus.inspect} without a catalog error correctly" do
        run = described_class.new(10, exitstatus, false)
        expect(run.successful?).to eq(expected[:successful])
        expect(run.catalog_failed?).to eq(expected[:catalog_failed])
      end
    end

    it 'treats a run that fell back to the cached catalog as a catalog failure' do
      expect(described_class.new(10, 6, true).catalog_failed?).to be true
    end
  end

  describe '#bootstrap_java_args' do
    let(:java_args) { @bootstrap.send(:bootstrap_java_args, '/var/cache/pserver_tmp').split }

    it 'takes the JVM out of FIPS mode on both Java 21 and Java 25' do
      expect(java_args).to include('-Dcom.redhat.fips=false', '-Dredhat.crypto-policies=false')
    end

    it "keeps the system's crypto policy" do
      expect(java_args).to include('-Djava.security.properties=/etc/crypto-policies/back-ends/java.config')
    end

    it 'sets the memory and the temporary directory' do
      expect(java_args).to include('-Xms2g', '-Xmx2g', '-Djava.io.tmpdir=/var/cache/pserver_tmp')
    end
  end

  describe '#track_output' do
    before(:each) do
      allow(@bootstrap).to receive(:ensure_puppetserver_running)
    end

    cached_catalog_cmd = 'echo "Info: Using configured environment"; ' \
                         'echo "Error: Could not retrieve catalog from remote server: Error 500" >&2; ' \
                         'echo "Info: Using cached catalog"; exit 6'

    [true, false].each do |track|
      context "with track=#{track}" do
        before(:each) do
          @bootstrap.instance_variable_set(:@track, track)
        end

        it 'returns the exit code and line count of a successful run' do
          run = nil
          expect { run = @bootstrap.send(:track_output, 'echo one; echo two; exit 2') }.to output.to_stdout
          expect(run.exitstatus).to eq(2)
          expect(run.linecount).to eq(2)
          expect(run.catalog_error).to be false
          expect(run.successful?).to be true
        end

        it 'detects a catalog retrieval failure reported on stderr' do
          run = nil
          expect { run = @bootstrap.send(:track_output, "sh -c '#{cached_catalog_cmd}'") }.to output.to_stdout
          expect(run.exitstatus).to eq(6)
          expect(run.linecount).to eq(3)
          expect(run.catalog_failed?).to be true
        end

        it 'runs the command with an untranslated locale' do
          language = ENV.fetch('LANGUAGE', nil)
          ENV['LANGUAGE'] = 'de'
          run = nil
          expect {
            run = @bootstrap.send(:track_output, 'test "$LC_ALL" = C.UTF-8 && test -z "$LANGUAGE"')
          }.to output.to_stdout
          expect(run.exitstatus).to eq(0)
        ensure
          ENV['LANGUAGE'] = language
        end
      end
    end

    it 'does not re-run the command when its exit code cannot be determined' do
      allow(Process).to receive(:wait2).and_raise(Errno::ECHILD)
      expect(Open3).not_to receive(:capture2e)
      run = nil
      expect { run = @bootstrap.send(:track_output, 'exit 0') }.to output.to_stdout
      expect(run.exitstatus).to be_nil
      expect(run.catalog_failed?).to be true
    end
  end

  describe '#check_final_agent_run' do
    before(:each) do
      @bootstrap.instance_variable_set(:@logfile, File.open(File::NULL, 'w'))
    end

    it 'succeeds when the final run applied a catalog' do
      run = Simp::Cli::Commands::Bootstrap::AgentRun.new(10, 0, false)
      expect { @bootstrap.send(:check_final_agent_run, run) }.not_to raise_error
    end

    it 'fails when the final run fell back to the cached catalog' do
      run = Simp::Cli::Commands::Bootstrap::AgentRun.new(10, 4, true)
      expect {
        expect { @bootstrap.send(:check_final_agent_run, run) }.to raise_error(Simp::Cli::ProcessingError)
      }.to output(%r{SIMP Bootstrap Failed!.*exit code 4.*NOT been fully configured.*/dev/null}m).to_stdout_from_any_process
    end

    it 'fails when the final run could not run at all' do
      run = Simp::Cli::Commands::Bootstrap::AgentRun.new(10, 1, false)
      expect {
        expect { @bootstrap.send(:check_final_agent_run, run) }.to raise_error(Simp::Cli::ProcessingError)
      }.to output(%r{exit code 1.*puppet agent --enable}m).to_stdout_from_any_process
    end
  end
end
