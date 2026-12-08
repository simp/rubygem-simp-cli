# frozen_string_literal: true

require 'simp/cli/config/items/action/configure_network_action'
require_relative '../spec_helper'

describe Simp::Cli::Config::Item::ConfigureNetworkAction do
  let(:nmcli) { '/usr/bin/nmcli' }
  let(:cmd_prefix) do
    [
      'FACTER_ipaddress=XXX',
      'puppet apply',
      '--modulepath=/some/module/path',
      '--digest_algorithm=sha256',
    ].join(' ')
  end

  before :each do
    stub_const('Simp::Cli::SIMP_MODULES_INSTALL_PATH', '')
    @puppet_env_info = {
      :puppet_config => { 'modulepath' => '/some/module/path' }
    }
    @ci = described_class.new(@puppet_env_info)
    allow(Simp::Cli::Utils).to receive(:show_wait_spinner).and_yield
    allow(Facter).to receive(:clear)
  end

  # Stubs what nmcli reports for eth0; +uuid+ nil means no active profile
  def stub_nmcli(type: 'ethernet', uuid: nil, id: nil, filename: nil)
    allow(Facter::Core::Execution).to receive(:which).with('nmcli').and_return(nmcli)
    allow(@ci).to receive(:run_command)
      .with("#{nmcli} -g GENERAL.TYPE,GENERAL.CON-UUID device show eth0", true)
      .and_return({ status: true, stdout: "#{type}\n#{uuid}\n", stderr: '' })
    return unless uuid

    allow(@ci).to receive(:run_command)
      .with("#{nmcli} -g connection.id connection show uuid #{uuid}", true)
      .and_return({ status: true, stdout: "#{id}\n", stderr: '' })
    allow(@ci).to receive(:run_command)
      .with("#{nmcli} -g UUID,FILENAME connection show", true)
      .and_return({ status: true, stdout: "00000000-0000-0000-0000-000000000000:/etc/NetworkManager/system-connections/other.nmconnection\n#{uuid}:#{filename}\n", stderr: '' })
  end

  # Stubs 'puppet apply', capturing the manifest it is given
  def stub_apply(result = true)
    allow(@ci).to receive(:execute) do |cmd|
      expect(cmd).to start_with("#{cmd_prefix} ")
      @manifest = File.read(cmd.split.last)
      result
    end
  end

  def stub_ipaddress(ipaddress)
    allow(Facter).to receive(:value).with('ipaddress_eth0').and_return(ipaddress)
  end

  describe '#apply' do
    context 'static' do
      before(:each) do
        @ci.config_items = init_config_items
        stub_nmcli
        stub_apply
        stub_ipaddress('10.0.71.50')
      end

      it 'applies an nm::connection with a manual address, and resolv' do
        @ci.apply

        expect(@ci.applied_status).to eq :succeeded
        expect(@manifest).to eq(<<~MANIFEST)
          nm::connection { 'eth0':
            content        => { 'connection' => { 'id' => 'eth0', 'type' => 'ethernet', 'interface-name' => 'eth0' }, 'ethernet' => {}, 'ipv4' => { 'method' => 'manual', 'address1' => '10.0.71.50/24,10.0.71.1' }, 'ipv6' => { 'method' => 'auto' } },
            activate       => true,
            replaces_ifcfg => 'eth0',
          }
          class { 'resolv':
            resolv_domain  => 'mytest.local',
            servers        => ['10.0.71.7', '8.8.8.8'],
            search         => ['mytest.local'],
            named_autoconf => false,
          }
        MANIFEST
      end

      it 'converts the netmask to a prefix length' do
        @ci.config_items['cli::network::netmask'].value = '255.255.240.0'
        @ci.apply

        expect(@manifest).to include("'address1' => '10.0.71.50/20,10.0.71.1'")
      end

      it 'sets applied_status to :failed when puppet apply fails' do
        stub_apply(false)
        @ci.apply

        expect(@ci.applied_status).to eq :failed
      end

      it 'sets applied_status to :failed when the interface does not get the address' do
        stub_ipaddress('10.0.71.99')
        expect { @ci.apply }.to output(%r{eth0 has IP address 10.0.71.99, not 10.0.71.50}).to_stdout_from_any_process

        expect(@ci.applied_status).to eq :failed
      end
    end

    context 'dhcp' do
      before(:each) do
        @ci.config_items = init_config_items('cli::network::dhcp' => 'dhcp')
        stub_apply
        stub_ipaddress('10.0.71.50')
      end

      it 'applies an nm::connection using DHCP, without resolv' do
        stub_nmcli
        @ci.apply

        expect(@ci.applied_status).to eq :succeeded
        expect(@manifest).to include("'ipv4' => { 'method' => 'auto' }")
        expect(@manifest).not_to include('resolv')
      end

      it 'rewrites an active keyfile profile in place' do
        stub_nmcli(uuid: 'a4160000-3acc-5f60-ac5f-9d9011ab7c25',
                   id: "cloud-init eth0's",
                   filename: '/etc/NetworkManager/system-connections/cloud-init-eth0.nmconnection')
        @ci.apply

        expect(@manifest).to start_with("nm::connection { 'cloud-init-eth0':")
        expect(@manifest).to include("'connection' => { 'id' => 'cloud-init eth0\\'s', 'type' => 'ethernet', 'interface-name' => 'eth0', " \
                                     "'uuid' => 'a4160000-3acc-5f60-ac5f-9d9011ab7c25' }")
        expect(@manifest).to include("replaces_ifcfg => 'eth0'")
      end

      it 'replaces an active ifcfg profile with a keyfile' do
        stub_nmcli(uuid: '5fb06bd0-0bb0-7ffb-45f1-d6edd65f3e03',
                   id: 'System eth0',
                   filename: '/etc/sysconfig/network-scripts/ifcfg-System_eth0')
        @ci.apply

        expect(@manifest).to start_with("nm::connection { 'eth0':")
        expect(@manifest).to include("'id' => 'System eth0'")
        expect(@manifest).to include("'uuid' => '5fb06bd0-0bb0-7ffb-45f1-d6edd65f3e03'")
        expect(@manifest).to include("replaces_ifcfg => 'System_eth0'")
      end

      it 'writes a new profile when the active one is not stored on disk' do
        stub_nmcli(uuid: '11111111-2222-3333-4444-555555555555',
                   id: 'Wired connection 1',
                   filename: '/run/NetworkManager/system-connections/Wired connection 1.nmconnection')
        @ci.apply

        expect(@manifest).to start_with("nm::connection { 'eth0':")
        expect(@manifest).to include("'id' => 'eth0'")
        expect(@manifest).not_to include('uuid')
      end

      it 'writes a new profile when nmcli is not installed' do
        allow(Facter::Core::Execution).to receive(:which).with('nmcli').and_return(nil)
        @ci.apply

        expect(@ci.applied_status).to eq :succeeded
        expect(@manifest).to start_with("nm::connection { 'eth0':")
      end

      it 'refuses to configure a device that is not ethernet' do
        stub_nmcli(type: 'bond')
        expect(@ci).not_to receive(:execute)
        expect { @ci.apply }.to output(%r{eth0 is a NetworkManager 'bond' device}).to_stdout_from_any_process

        expect(@ci.applied_status).to eq :failed
      end

      it 'sets applied_status to :failed when the interface gets no address' do
        stub_nmcli
        stub_ipaddress(nil)
        expect { @ci.apply }.to output(%r{Failed to obtain IP address for eth0 from DHCP}).to_stdout_from_any_process

        expect(@ci.applied_status).to eq :failed
      end
    end
  end

  describe '#unescape_nmcli' do
    it 'removes the escaping from nmcli terse output' do
      expect(@ci.unescape_nmcli('a\\:b\\\\c')).to eq 'a:b\\c'
    end
  end

  describe '#apply_summary' do
    it 'reports unattempted status when #apply not called' do
      expect(@ci.apply_summary).to eq 'Configuration of a network interface unattempted'
    end
  end

  # helper method to create a number of previous answers
  def init_config_items(extra_answers = {})
    answers = {}
    things  = {
      'CliNetworkInterface' => 'eth0',
      'CliNetworkDHCP' => 'static',
      'CliNetworkHostname' => 'myhost.mytest.local',
      'CliNetworkIPAddress' => '10.0.71.50',
      'CliNetworkNetmask' => '255.255.255.0',
      'CliNetworkGateway' => '10.0.71.1',
      'SimpOptionsDNSServers' => ['10.0.71.7', '8.8.8.8'],
      'SimpOptionsDNSSearch' => 'mytest.local'
    }
    things.each do |name, value|
      item = Simp::Cli::Config::Item.const_get(name).new(@puppet_env_info)
      item.value = if extra_answers.key?(item.key)
                     extra_answers.fetch(item.key)
                   else
                     value
                   end
      answers[item.key] = item
    end
    answers
  end

  it_behaves_like "an Item that doesn't output YAML"
  # it_behaves_like "a child of Simp::Cli::Config::Item"
end
