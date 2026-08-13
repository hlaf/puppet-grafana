require 'spec_helper'

describe Puppet::Type.type(:grafana_service_account) do
  let(:account) do
    described_class.new(name: 'readonly', grafana_url: 'http://example.com', role: 'Viewer')
  end

  context 'when setting parameters' do
    it "fails if grafana_url isn't HTTP-based" do
      expect do
        described_class.new(name: 'readonly', grafana_url: 'example.com', ensure: :present)
      end.to raise_error(Puppet::Error, %r{not a valid URL})
    end

    it 'rejects an invalid role' do
      expect do
        described_class.new(name: 'readonly', grafana_url: 'http://example.com', role: 'Superuser', ensure: :present)
      end.to raise_error(Puppet::Error, %r{Invalid value})
    end

    # rubocop:disable RSpec/MultipleExpectations
    it 'accepts valid parameters' do
      expect(account[:name]).to eq('readonly')
      expect(account[:grafana_url]).to eq('http://example.com')
      expect(account[:role]).to eq('Viewer')
    end
    # rubocop:enable RSpec/MultipleExpectations

    it 'defaults role to Viewer' do
      resource = described_class.new(name: 'readonly', grafana_url: 'http://example.com')
      expect(resource.should(:role)).to eq('Viewer')
    end

    it 'autorequires the grafana-server for proper ordering' do
      catalog = Puppet::Resource::Catalog.new
      service = Puppet::Type.type(:service).new(name: 'grafana-server')
      catalog.add_resource service
      catalog.add_resource account

      relationship = account.autorequire.find do |rel|
        (rel.source.to_s == 'Service[grafana-server]') && (rel.target.to_s == account.to_s)
      end
      expect(relationship).to be_a Puppet::Relationship
    end

    it 'does not autorequire the service when it is not managed' do
      catalog = Puppet::Resource::Catalog.new
      catalog.add_resource account
      expect(account.autorequire).to be_empty
    end
  end
end
