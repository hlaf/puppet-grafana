require 'spec_helper'
require 'json'

describe Puppet::Type.type(:grafana_alert_rule).provider(:grafana) do
  let(:content) do
    {
      'uid' => 'slow-1', 'folderUID' => 'f1', 'ruleGroup' => 'g1', 'condition' => 'alert', 'for' => '12h',
      'data' => [
        { 'refId' => 'a', 'datasourceUid' => 'ds-1', 'model' => { 'target' => 'a.b' } },
        { 'refId' => 'b', 'datasourceUid' => 'ds-1', 'model' => { 'target' => 'a.c' } },
        { 'refId' => 'alert', 'datasourceUid' => '__expr__', 'model' => { 'type' => 'math', 'expression' => '$a > $b' } }
      ]
    }
  end
  let(:params) do
    {
      title: 'Slow pipeline',
      grafana_url: 'http://example.com',
      grafana_user: 'admin',
      grafana_password: 'secret',
      content: content.to_json,
      ensure: :present
    }
  end
  let(:resource) { Puppet::Type.type(:grafana_alert_rule).new(params) }
  let(:provider) { resource.provider }
  let(:saved_body) { content.merge('title' => 'Slow pipeline') }

  def http(code, body)
    double('response', code: code, body: body)
  end

  def found(uid)
    http('200', { 'id' => 4, 'uid' => uid, 'title' => 'Slow pipeline', 'provenance' => 'api' }.to_json)
  end

  def references_found
    allow(provider).to receive(:send_request).with('GET', '/api/folders/f1').and_return(http('200', '{}'))
    allow(provider).to receive(:send_request).with('GET', '/api/datasources/uid/ds-1').and_return(http('200', '{}'))
  end

  describe '#exists?' do
    it 'looks the rule up by the uid in the content' do
      allow(provider).to receive(:send_request)
        .with('GET', '/api/v1/provisioning/alert-rules/slow-1').and_return(found('slow-1'))
      expect(provider.exists?).to be true
    end

    it 'is false on a 404' do
      allow(provider).to receive(:send_request).and_return(http('404', 'null'))
      expect(provider.exists?).to be false
    end

    it 'raises on any other status' do
      allow(provider).to receive(:send_request).and_return(http('500', 'boom'))
      expect { provider.exists? }.to raise_error(%r{Failed to retrieve alert rule Slow pipeline})
    end

    it 'raises when the body is not JSON' do
      allow(provider).to receive(:send_request).and_return(http('200', 'not-json'))
      expect { provider.exists? }.to raise_error(%r{Failed to parse response})
    end

    it 'fetches only once per provider instance' do
      expect(provider).to receive(:send_request).once.and_return(found('slow-1'))
      provider.exists?
      provider.content
    end

    context 'without content' do
      let(:params) { { title: 'Slow pipeline', grafana_url: 'http://example.com', ensure: :absent } }

      it 'finds the rule by exact title' do
        allow(provider).to receive(:send_request).with('GET', '/api/v1/provisioning/alert-rules')
                                                 .and_return(http('200', [{ 'uid' => 'x', 'title' => 'Slow pipeline 2' },
                                                                          { 'uid' => 'y', 'title' => 'Slow pipeline' }].to_json))
        allow(provider).to receive(:send_request).with('GET', '/api/v1/provisioning/alert-rules/y').and_return(found('y'))
        expect(provider.exists?).to be true
      end

      it 'is false when no title matches' do
        allow(provider).to receive(:send_request).and_return(http('200', '[]'))
        expect(provider.exists?).to be false
      end

      it 'treats a non-list answer as no match' do
        allow(provider).to receive(:send_request).and_return(http('200', '{}'))
        expect(provider.exists?).to be false
      end

      it 'refuses to guess between two rules with the title' do
        allow(provider).to receive(:send_request).and_return(http('200', [{ 'uid' => 'a', 'title' => 'Slow pipeline' },
                                                                          { 'uid' => 'b', 'title' => 'Slow pipeline' }].to_json))
        expect { provider.exists? }.to raise_error(%r{Found 2 alert rules titled Slow pipeline; refusing to guess})
      end

      it 'raises when the list fails' do
        allow(provider).to receive(:send_request).and_return(http('403', 'denied'))
        expect { provider.exists? }.to raise_error(%r{Failed to list alert rules})
      end
    end
  end

  describe '#create' do
    before do
      references_found
      allow(provider).to receive(:send_request).with('GET', '/api/v1/provisioning/alert-rules/slow-1').and_return(http('404', 'null'))
    end

    it 'posts the content with the resource title, checking each datasource once' do
      expect(provider).to receive(:send_request).with('GET', '/api/datasources/uid/ds-1').once.and_return(http('200', '{}'))
      expect(provider).to receive(:send_request).with('POST', '/api/v1/provisioning/alert-rules', saved_body)
                                                .and_return(http('201', { 'uid' => 'slow-1' }.to_json))
      provider.create
    end

    it 'refuses a folder Grafana cannot find, before saving' do
      allow(provider).to receive(:send_request).with('GET', '/api/folders/f1').and_return(http('404', '{"message":"folder not found"}'))
      expect(provider).not_to receive(:send_request).with('POST', anything, anything)
      expect { provider.create }.to raise_error(%r{Slow pipeline refers to folder f1, which Grafana cannot find})
    end

    it 'refuses a datasource Grafana cannot find, before saving' do
      allow(provider).to receive(:send_request).with('GET', '/api/datasources/uid/ds-1').and_return(http('404', '{}'))
      expect(provider).not_to receive(:send_request).with('POST', anything, anything)
      expect { provider.create }.to raise_error(%r{refers to datasource ds-1, which Grafana cannot find})
    end

    it 'raises when the save fails' do
      allow(provider).to receive(:send_request).with('POST', '/api/v1/provisioning/alert-rules', anything)
                                               .and_return(http('400', '{"message":"a conflicting alert rule is found"}'))
      expect { provider.create }.to raise_error(%r{Failed to save alert rule Slow pipeline .*conflicting})
    end

    it 'raises when Grafana saved under a different uid' do
      allow(provider).to receive(:send_request).with('POST', '/api/v1/provisioning/alert-rules', anything)
                                               .and_return(http('201', { 'uid' => 'other' }.to_json))
      expect { provider.create }.to raise_error(%r{saved alert rule Slow pipeline under uid other instead of slow-1})
    end
  end

  describe '#content=' do
    before do
      references_found
      allow(provider).to receive(:send_request).with('GET', '/api/v1/provisioning/alert-rules/slow-1').and_return(found('slow-1'))
    end

    it 'puts the content without server-owned keys and re-reads afterwards' do
      expect(provider).to receive(:send_request).with('PUT', '/api/v1/provisioning/alert-rules/slow-1', saved_body)
                                                .and_return(http('200', { 'uid' => 'slow-1' }.to_json))
      expect(provider.exists?).to be true
      provider.content = content.merge('id' => 4, 'orgID' => 1, 'updated' => 'then', 'provenance' => 'api')
      expect(provider.instance_variable_get(:@rule_fetched)).to be false
    end

    it 'expects 200 from an update' do
      allow(provider).to receive(:send_request).with('PUT', '/api/v1/provisioning/alert-rules/slow-1', anything)
                                               .and_return(http('201', { 'uid' => 'slow-1' }.to_json))
      expect { provider.content = content }.to raise_error(%r{Failed to save alert rule Slow pipeline})
    end
  end

  describe '#destroy' do
    before do
      allow(provider).to receive(:send_request).with('GET', '/api/v1/provisioning/alert-rules/slow-1').and_return(found('slow-1'))
    end

    it 'deletes by uid' do
      expect(provider).to receive(:send_request).with('DELETE', '/api/v1/provisioning/alert-rules/slow-1').and_return(http('204', ''))
      provider.destroy
    end

    it 'accepts a 200 as well' do
      allow(provider).to receive(:send_request).with('DELETE', '/api/v1/provisioning/alert-rules/slow-1').and_return(http('200', ''))
      expect { provider.destroy }.not_to raise_error
    end

    it 'raises when the delete fails' do
      allow(provider).to receive(:send_request).with('DELETE', '/api/v1/provisioning/alert-rules/slow-1').and_return(http('500', 'boom'))
      expect { provider.destroy }.to raise_error(%r{Failed to delete alert rule Slow pipeline})
    end
  end
end
