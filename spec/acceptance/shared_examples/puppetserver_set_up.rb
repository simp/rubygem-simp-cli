# frozen_string_literal: true

shared_examples 'puppetserver set up' do |server|
  context 'puppetserver install and set up' do
    it 'ensures hostname is set to a FQDN' do
      # FQDN fact seems to be correct even though all the places hostname must
      # be set may not be.
      fqdn = fact_on(server, 'fqdn')
      on(server, "hostnamectl set-hostname #{fqdn}")
    end

    it 'installs puppetserver' do
      server.install_package('puppetserver')
    end

    it 'configures agent to talk to puppetserver' do
      server_fqdn = fact_on(server, 'fqdn')
      on(server, "puppet config set server #{server_fqdn}")
    end
  end
end
