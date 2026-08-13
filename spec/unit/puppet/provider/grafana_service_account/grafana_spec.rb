require 'spec_helper'

describe Puppet::Type.type(:grafana_service_account).provider(:grafana) do
  let(:params) do
    {
      name: 'readonly',
      grafana_url: 'http://example.com',
      grafana_user: 'admin',
      grafana_password: 'secret',
      role: 'Viewer',
      ensure: :present
    }
  end
  let(:resource) { Puppet::Type.type(:grafana_service_account).new(params) }
  let(:provider) { resource.provider }

  def http(code, body)
    double('response', code: code, body: body)
  end

  def one_account(id, role)
    http('200', { 'serviceAccounts' => [{ 'id' => id, 'name' => 'readonly', 'role' => role }] }.to_json)
  end

  describe '#exists?' do
    it 'is true when an exact-name match is returned' do
      allow(provider).to receive(:send_request)
        .with('GET', '/api/serviceaccounts/search', nil, 'query' => 'readonly')
        .and_return(one_account(7, 'Viewer'))
      expect(provider.exists?).to be true
    end

    it 'is false when there is no exact-name match' do
      allow(provider).to receive(:send_request)
        .and_return(http('200', { 'serviceAccounts' => [{ 'id' => 1, 'name' => 'other', 'role' => 'Admin' }] }.to_json))
      expect(provider.exists?).to be false
    end

    it 'is false when the account list is absent' do
      allow(provider).to receive(:send_request).and_return(http('200', {}.to_json))
      expect(provider.exists?).to be false
    end

    it 'raises when the search request fails' do
      allow(provider).to receive(:send_request).and_return(http('500', 'boom'))
      expect { provider.exists? }.to raise_error(%r{Failed to search service accounts})
    end

    it 'raises when the response body is not JSON' do
      allow(provider).to receive(:send_request).and_return(http('200', 'not-json'))
      expect { provider.exists? }.to raise_error(%r{Failed to parse response})
    end

    it 'refuses to guess when more than one exact match exists' do
      allow(provider).to receive(:send_request).and_return(
        http('200', { 'serviceAccounts' => [
          { 'id' => 1, 'name' => 'readonly', 'role' => 'Viewer' },
          { 'id' => 2, 'name' => 'readonly', 'role' => 'Admin' }
        ] }.to_json)
      )
      expect { provider.exists? }.to raise_error(%r{refusing to guess})
    end
  end

  describe '#create' do
    it 'POSTs name and role and accepts 201 Created' do
      expect(provider).to receive(:send_request)
        .with('POST', '/api/serviceaccounts', 'name' => 'readonly', 'role' => 'Viewer')
        .and_return(http('201', '{}'))
      provider.create
    end

    it 'raises when creation fails' do
      allow(provider).to receive(:send_request).and_return(http('400', 'bad'))
      expect { provider.create }.to raise_error(%r{Failed to create service account})
    end
  end

  describe '#role' do
    before do
      allow(provider).to receive(:send_request)
        .with('GET', '/api/serviceaccounts/search', nil, 'query' => 'readonly')
        .and_return(one_account(7, 'Editor'))
    end

    it 'reads the current role from the search hit' do
      expect(provider.role).to eq('Editor')
    end

    it 'PATCHes the account on drift' do
      expect(provider).to receive(:send_request)
        .with('PATCH', '/api/serviceaccounts/7', 'role' => 'Viewer')
        .and_return(http('200', '{}'))
      provider.role = 'Viewer'
    end

    it 'raises when the PATCH fails' do
      allow(provider).to receive(:send_request)
        .with('PATCH', '/api/serviceaccounts/7', 'role' => 'Viewer')
        .and_return(http('500', 'boom'))
      expect { provider.role = 'Viewer' }.to raise_error(%r{Failed to update service account})
    end
  end

  describe '#destroy' do
    before do
      allow(provider).to receive(:send_request)
        .with('GET', '/api/serviceaccounts/search', nil, 'query' => 'readonly')
        .and_return(one_account(7, 'Viewer'))
    end

    it 'DELETEs the account' do
      expect(provider).to receive(:send_request)
        .with('DELETE', '/api/serviceaccounts/7')
        .and_return(http('200', '{}'))
      provider.destroy
    end

    it 'raises when the delete fails' do
      allow(provider).to receive(:send_request)
        .with('DELETE', '/api/serviceaccounts/7')
        .and_return(http('500', 'boom'))
      expect { provider.destroy }.to raise_error(%r{Failed to delete service account})
    end
  end
end
