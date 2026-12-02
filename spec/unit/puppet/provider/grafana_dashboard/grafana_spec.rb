require 'spec_helper'
require 'json'

describe Puppet::Type.type(:grafana_dashboard).provider(:grafana) do
  let(:content) { { 'uid' => 'perf-1', 'panels' => [{ 'id' => 2, 'title' => 'cycle time' }] } }
  let(:params) do
    {
      title: 'Performance',
      grafana_url: 'http://example.com',
      grafana_user: 'admin',
      grafana_password: 'secret',
      content: content.to_json,
      ensure: :present
    }
  end
  let(:resource) { Puppet::Type.type(:grafana_dashboard).new(params) }
  let(:provider) { resource.provider }

  def http(code, body)
    double('response', code: code, body: body)
  end

  def server_dashboard(uid, version)
    { 'id' => 9, 'uid' => uid, 'title' => 'Performance', 'version' => version,
      'panels' => [{ 'id' => 2, 'title' => 'cycle time' }] }
  end

  def found(uid, version)
    http('200', { 'meta' => {}, 'dashboard' => server_dashboard(uid, version) }.to_json)
  end

  def search_result(entries)
    http('200', entries.to_json)
  end

  describe '#exists?' do
    it 'looks the dashboard up by the uid in the content' do
      allow(provider).to receive(:send_request)
        .with('GET', '/api/dashboards/uid/perf-1').and_return(found('perf-1', 3))
      expect(provider.exists?).to be true
    end

    it 'is false on a 404' do
      allow(provider).to receive(:send_request).and_return(http('404', '{"message":"Dashboard not found"}'))
      expect(provider.exists?).to be false
    end

    it 'raises on any other status' do
      allow(provider).to receive(:send_request).and_return(http('500', 'boom'))
      expect { provider.exists? }.to raise_error(%r{Failed to retrieve dashboard Performance})
    end

    it 'raises when the body is not JSON' do
      allow(provider).to receive(:send_request).and_return(http('200', 'not-json'))
      expect { provider.exists? }.to raise_error(%r{Failed to parse response})
    end

    it 'fetches only once per provider instance' do
      expect(provider).to receive(:send_request).once.and_return(found('perf-1', 3))
      provider.exists?
      provider.content
    end

    context 'when the content has no uid' do
      let(:content) { { 'panels' => [] } }

      it 'finds the dashboard by exact title in the General folder' do
        allow(provider).to receive(:send_request)
          .with('GET', '/api/search', nil, 'type' => 'dash-db', 'query' => 'Performance')
          .and_return(search_result([
                                      { 'uid' => 'other', 'title' => 'Performance 2' },
                                      { 'uid' => 'infolder', 'title' => 'Performance', 'folderUid' => 'f1' },
                                      { 'uid' => 'gen', 'title' => 'Performance', 'folderUid' => '' }
                                    ]))
        allow(provider).to receive(:send_request)
          .with('GET', '/api/dashboards/uid/gen').and_return(found('gen', 1))
        expect(provider.exists?).to be true
      end

      it 'is false when no title matches' do
        allow(provider).to receive(:send_request).and_return(search_result([]))
        expect(provider.exists?).to be false
      end

      it 'treats a non-list search answer as no match' do
        allow(provider).to receive(:send_request).and_return(http('200', '{}'))
        expect(provider.exists?).to be false
      end

      it 'refuses to guess between two exact title matches' do
        allow(provider).to receive(:send_request).and_return(search_result([
                                                                             { 'uid' => 'a', 'title' => 'Performance' },
                                                                             { 'uid' => 'b', 'title' => 'Performance' }
                                                                           ]))
        expect { provider.exists? }.to raise_error(%r{Found 2 dashboards titled Performance; refusing to guess})
      end

      it 'raises when the search fails' do
        allow(provider).to receive(:send_request).and_return(http('500', 'boom'))
        expect { provider.exists? }.to raise_error(%r{Failed to search dashboards})
      end
    end
  end

  describe '#create' do
    it 'posts the content with overwrite, the resource title and the uid' do
      allow(provider).to receive(:send_request).with('GET', '/api/search', nil, anything).and_return(search_result([]))
      expect(provider).to receive(:send_request).with(
        'POST', '/api/dashboards/db',
        'dashboard' => { 'uid' => 'perf-1', 'title' => 'Performance', 'panels' => [{ 'id' => 2, 'title' => 'cycle time' }] },
        'overwrite' => true, 'message' => 'Managed by Puppet'
      ).and_return(http('200', { 'uid' => 'perf-1', 'version' => 1 }.to_json))
      provider.create
    end

    it 'refuses when another General-folder dashboard already has the title' do
      allow(provider).to receive(:send_request).with('GET', '/api/search', nil, anything)
                                               .and_return(search_result([{ 'uid' => 'someone-else', 'title' => 'Performance' }]))
      expect(provider).not_to receive(:send_request).with('POST', anything, anything)
      expect { provider.create }.to raise_error(%r{already used by uid someone-else.*refusing to overwrite})
    end

    it 'raises when Grafana saved under a different uid' do
      allow(provider).to receive(:send_request).with('GET', '/api/search', nil, anything).and_return(search_result([]))
      allow(provider).to receive(:send_request).with('POST', '/api/dashboards/db', anything)
                                               .and_return(http('200', { 'uid' => 'hijacked' }.to_json))
      expect { provider.create }.to raise_error(%r{saved dashboard Performance under uid hijacked instead of perf-1})
    end

    it 'raises when the save fails' do
      allow(provider).to receive(:send_request).with('GET', '/api/search', nil, anything).and_return(search_result([]))
      allow(provider).to receive(:send_request).with('POST', '/api/dashboards/db', anything)
                                               .and_return(http('412', '{"status":"name-exists"}'))
      expect { provider.create }.to raise_error(%r{Failed to save dashboard Performance})
    end

    context 'when the content has no uid' do
      let(:content) { { 'panels' => [] } }

      it 'lets Grafana assign one' do
        allow(provider).to receive(:send_request).with('GET', '/api/search', nil, anything).and_return(search_result([]))
        expect(provider).to receive(:send_request).with(
          'POST', '/api/dashboards/db',
          'dashboard' => { 'title' => 'Performance', 'panels' => [] }, 'overwrite' => true, 'message' => 'Managed by Puppet'
        ).and_return(http('200', { 'uid' => 'generated' }.to_json))
        provider.create
      end
    end
  end

  describe '#content=' do
    it 'drops id and version, keeps the uid, and re-reads afterwards' do
      allow(provider).to receive(:send_request).with('GET', '/api/dashboards/uid/perf-1').and_return(found('perf-1', 3))
      allow(provider).to receive(:send_request).with('GET', '/api/search', nil, anything)
                                               .and_return(search_result([{ 'uid' => 'perf-1', 'title' => 'Performance' }]))
      expect(provider).to receive(:send_request).with(
        'POST', '/api/dashboards/db',
        'dashboard' => { 'uid' => 'perf-1', 'title' => 'Performance', 'panels' => [] },
        'overwrite' => true, 'message' => 'Managed by Puppet'
      ).and_return(http('200', { 'uid' => 'perf-1', 'version' => 4 }.to_json))
      expect(provider.exists?).to be true
      provider.content = { 'uid' => 'perf-1', 'id' => 9, 'version' => 3, 'panels' => [] }
      expect(provider.instance_variable_get(:@dashboard_fetched)).to be false
    end

    context 'when the content has no uid' do
      let(:content) { { 'panels' => [] } }

      it 'saves under the uid of the dashboard found by title' do
        allow(provider).to receive(:send_request).with('GET', '/api/search', nil, anything)
                                                 .and_return(search_result([{ 'uid' => 'gen', 'title' => 'Performance' }]))
        allow(provider).to receive(:send_request).with('GET', '/api/dashboards/uid/gen').and_return(found('gen', 1))
        expect(provider).to receive(:send_request).with(
          'POST', '/api/dashboards/db',
          'dashboard' => { 'panels' => [], 'title' => 'Performance', 'uid' => 'gen' },
          'overwrite' => true, 'message' => 'Managed by Puppet'
        ).and_return(http('200', { 'uid' => 'gen' }.to_json))
        provider.content = { 'panels' => [] }
      end
    end
  end

  describe '#destroy' do
    it 'deletes by uid' do
      allow(provider).to receive(:send_request).with('GET', '/api/dashboards/uid/perf-1').and_return(found('perf-1', 3))
      expect(provider).to receive(:send_request).with('DELETE', '/api/dashboards/uid/perf-1')
                                                .and_return(http('200', '{"title":"Performance"}'))
      provider.destroy
    end

    it 'raises when the delete fails' do
      allow(provider).to receive(:send_request).with('GET', '/api/dashboards/uid/perf-1').and_return(found('perf-1', 3))
      allow(provider).to receive(:send_request).with('DELETE', '/api/dashboards/uid/perf-1').and_return(http('500', 'boom'))
      expect { provider.destroy }.to raise_error(%r{Failed to delete dashboard Performance})
    end
  end
end
