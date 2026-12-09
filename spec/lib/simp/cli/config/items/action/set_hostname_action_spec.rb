# frozen_string_literal: true

require 'simp/cli/config/items/action/set_hostname_action'

require_relative '../spec_helper'

describe Simp::Cli::Config::Item::SetHostnameAction do
  before :each do
    @ci = described_class.new
  end

  describe '#apply' do
    let(:cli_network_hostname) do
      item = Simp::Cli::Config::Item::CliNetworkHostname.new
      item.value = 'foo.bar.baz'
      item
    end

    let(:cli_network_dhcp) do
      item = Simp::Cli::Config::Item::CliNetworkDHCP.new
      item.value = 'static'
      item
    end

    let(:cli_network_interface) do
      item = Simp::Cli::Config::Item::CliNetworkInterface.new
      item.value = 'eth0'
      item
    end

    before :each do
      @ci.config_items = {
        cli_network_hostname.key => cli_network_hostname,
        cli_network_dhcp.key => cli_network_dhcp,
        cli_network_interface.key => cli_network_interface
      }
      allow(Simp::Cli::Utils).to receive(:show_wait_spinner).and_yield
    end

    context 'with hostnamectl' do
      before :each do
        allow(Facter::Core::Execution).to receive(:which).with('hostnamectl').and_return('/usr/bin/hostnamectl')
      end

      it 'sets the hostname with hostnamectl only' do
        expect(@ci).to receive(:execute).with('hostnamectl set-hostname foo.bar.baz').and_return(true)
        expect(@ci).not_to receive(:execute).with(%r{\Ahostname |/etc/sysconfig/network})
        expect(File).not_to receive(:open)

        @ci.apply

        expect(@ci.applied_status).to eq :succeeded
      end

      context 'when the interface is configured via DHCP' do
        let(:uuid) { '5fb06bd0-0bb0-7ffb-45f1-d6edd65f3e03' }
        let(:show_cmd) { '/usr/bin/nmcli -g GENERAL.CON-UUID device show eth0' }

        before :each do
          cli_network_dhcp.value = 'dhcp'
          allow(@ci).to receive(:execute).with('hostnamectl set-hostname foo.bar.baz').and_return(true)
          allow(Facter::Core::Execution).to receive(:which).with('nmcli').and_return('/usr/bin/nmcli')
          expect(Facter).to receive(:clear)
        end

        it 'reconnects the active NetworkManager connection by UUID' do
          expect(@ci).to receive(:run_command).with(show_cmd, true).and_return(status: true, stdout: "#{uuid}\n", stderr: '')
          expect(@ci).to receive(:execute).with("/usr/bin/nmcli connection up uuid #{uuid}").and_return(true)
          expect(@ci).not_to receive(:warn)

          @ci.apply

          expect(@ci.applied_status).to eq :succeeded
        end

        it 'warns and succeeds when the reconnect fails' do
          expect(@ci).to receive(:run_command).with(show_cmd, true).and_return(status: true, stdout: "#{uuid}\n", stderr: '')
          expect(@ci).to receive(:execute).with("/usr/bin/nmcli connection up uuid #{uuid}").and_return(false)
          expect(@ci).to receive(:warn).with(%r{Failed to restart eth0})

          @ci.apply

          expect(@ci.applied_status).to eq :succeeded
        end

        it 'warns and succeeds when the interface has no active connection' do
          expect(@ci).to receive(:run_command).with(show_cmd, true).and_return(status: true, stdout: "\n", stderr: '')
          expect(@ci).not_to receive(:execute).with(%r{connection up})
          expect(@ci).to receive(:warn).with(%r{eth0 has no active NetworkManager connection})

          @ci.apply

          expect(@ci.applied_status).to eq :succeeded
        end

        it 'warns and succeeds when nmcli is not installed' do
          allow(Facter::Core::Execution).to receive(:which).with('nmcli').and_return(nil)
          expect(@ci).not_to receive(:run_command)
          expect(@ci).to receive(:warn).with(%r{eth0 has no active NetworkManager connection})

          @ci.apply

          expect(@ci.applied_status).to eq :succeeded
        end
      end

      it 'sets applied_status to :failed when fails to set hostname' do
        expect(@ci).to receive(:execute).with('hostnamectl set-hostname foo.bar.baz').and_return(false)

        @ci.apply

        expect(@ci.applied_status).to eq :failed
      end
    end

    context 'without hostnamectl' do
      before :each do
        allow(Facter::Core::Execution).to receive(:which).with('hostnamectl').and_return(nil)
      end

      it 'sets the hostname with hostname and writes /etc/hostname' do
        expect(@ci).to receive(:execute).with('hostname foo.bar.baz').and_return(true)
        expect(File).to receive(:open).with('/etc/hostname', 'w')

        @ci.apply

        expect(@ci.applied_status).to eq :succeeded
      end

      it 'sets applied_status to :failed when fails to set hostname' do
        expect(@ci).to receive(:execute).with('hostname foo.bar.baz').and_return(false)
        expect(File).not_to receive(:open)

        @ci.apply

        expect(@ci.applied_status).to eq :failed
      end
    end
  end

  describe '#apply_summary' do
    it 'reports unattempted status when #apply not called' do
      expect(@ci.apply_summary).to eq 'Setting of hostname unattempted'
    end
  end

  it_behaves_like "an Item that doesn't output YAML"
end
