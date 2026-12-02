require 'spec_helper'
require 'json'

describe Puppet::Type.type(:grafana_alert_rule) do
  let(:content) do
    {
      'uid' => 'slow-1', 'title' => 'ignored', 'folderUID' => 'f1', 'ruleGroup' => 'g1', 'condition' => 'alert',
      'for' => '12h', 'noDataState' => 'OK', 'execErrState' => 'Error', 'isPaused' => false,
      'annotations' => { 'summary' => 'too slow' }, 'labels' => {},
      'data' => [
        { 'refId' => 'q', 'relativeTimeRange' => { 'from' => 3600, 'to' => 0 }, 'datasourceUid' => 'ds-1',
          'model' => { 'refId' => 'q', 'target' => 'a.b' } },
        { 'refId' => 'alert', 'relativeTimeRange' => { 'from' => 0, 'to' => 0 }, 'datasourceUid' => '__expr__',
          'model' => { 'refId' => 'alert', 'type' => 'math', 'expression' => '$q > 1' } }
      ]
    }
  end

  def rule(value)
    json = value.is_a?(String) ? value : value.to_json
    described_class.new name: 'Slow pipeline', grafana_url: 'http://example.com/', content: json, ensure: :present
  end

  context 'when setting parameters' do
    it "fails if grafana_url isn't HTTP-based" do
      expect do
        described_class.new name: 'foo', grafana_url: 'example.com', content: content.to_json, ensure: :present
      end.to raise_error(Puppet::Error, %r{not a valid URL})
    end

    it "fails if content isn't provided" do
      expect do
        described_class.new name: 'foo', grafana_url: 'http://example.com', ensure: :present
      end.to raise_error(Puppet::Error, %r{content is required})
    end

    it 'does not need content to remove a rule' do
      expect { described_class.new name: 'foo', grafana_url: 'http://example.com', ensure: :absent }.not_to raise_error
    end

    it "fails if content isn't JSON" do
      expect { rule('{invalid') }.to raise_error(Puppet::Error, %r{Invalid JSON})
    end

    it 'fails if content is not an object' do
      expect { rule([1]) }.to raise_error(Puppet::Error, %r{must be a JSON object})
    end

    it 'names every required key that is missing' do
      expect { rule('uid' => 'x', 'data' => []) }.to raise_error(Puppet::Error, %r{lacks folderUID, ruleGroup, condition})
    end

    it 'rejects a uid that could not be a path segment' do
      expect { rule(content.merge('uid' => '../admin')) }.to raise_error(Puppet::Error, %r{Invalid alert rule uid})
    end

    it 'rejects a uid longer than 40 characters' do
      expect { rule(content.merge('uid' => 'a' * 41)) }.to raise_error(Puppet::Error, %r{Invalid alert rule uid})
    end

    it 'rejects data that is not a list' do
      expect { rule(content.merge('data' => {})) }.to raise_error(Puppet::Error, %r{must be a list of queries})
    end

    it 'accepts valid parameters' do
      expect(rule(content)[:content]).to eq(content)
    end

    it 'autorequires the grafana-server for proper ordering' do
      catalog = Puppet::Resource::Catalog.new
      service = Puppet::Type.type(:service).new(name: 'grafana-server')
      resource = rule(content)
      catalog.add_resource service
      catalog.add_resource resource

      relationship = resource.autorequire.find do |rel|
        (rel.source.to_s == 'Service[grafana-server]') && (rel.target.to_s == resource.to_s)
      end
      expect(relationship).to be_a Puppet::Relationship
    end
  end

  describe 'content comparison' do
    let(:property) { rule(content).property(:content) }

    # What Grafana 10.2 returned for the content above (measured).
    let(:server) do
      stored = JSON.parse(content.to_json)
      stored.delete('labels')
      stored['title'] = 'Slow pipeline'
      stored['data'].each do |query|
        query['queryType'] = ''
        query['model']['intervalMs'] = 1000
        query['model']['maxDataPoints'] = 43_200
      end
      stored.merge('id' => 7, 'orgID' => 1, 'updated' => '2026-12-02T18:28:22Z', 'provenance' => 'api')
    end

    it 'ignores what the server adds, fills in or drops' do
      expect(property.insync?(server)).to be true
    end

    it 'compares durations by length, not spelling' do
      expect(property.insync?(server.merge('for' => '720m'))).to be true
      expect(rule(content.merge('for' => '7d')).property(:content).insync?(server.merge('for' => '1w'))).to be true
      expect(rule(content.merge('for' => '90m')).property(:content).insync?(server.merge('for' => '1h30m'))).to be true
    end

    it 'detects a changed duration' do
      expect(property.insync?(server.merge('for' => '6h'))).to be false
    end

    it 'compares a duration it cannot parse as text' do
      expect(rule(content.merge('for' => 'soon')).property(:content).insync?(server.merge('for' => 'soon'))).to be true
    end

    it 'treats an absent for, isPaused or label map as the server default' do
      bare = content.reject { |key, _| %w[for isPaused labels].include?(key) }
      expect(rule(bare).property(:content).insync?(server.merge('for' => '0s'))).to be true
    end

    it 'detects a changed threshold' do
      changed = JSON.parse(server.to_json)
      changed['data'][1]['model']['expression'] = '$q > 2'
      expect(property.insync?(changed)).to be false
    end

    it 'detects a hand-added label' do
      expect(property.insync?(server.merge('labels' => { 'team' => 'x' }))).to be false
    end

    it 'detects a paused rule' do
      expect(property.insync?(server.merge('isPaused' => true))).to be false
    end

    it 'keeps a non-object query as it is' do
      expect(rule(content.merge('data' => ['odd'])).property(:content).insync?(server.merge('data' => ['odd']))).to be true
    end

    it 'leaves a query without a model alone' do
      bare = content.merge('data' => [{ 'refId' => 'q' }])
      expect(rule(bare).property(:content).insync?(server.merge('data' => [{ 'refId' => 'q', 'queryType' => '' }]))).to be true
    end

    it 'is not in sync with a missing rule' do
      expect(property.insync?(nil)).to be false
    end

    it 'summarizes values instead of dumping whole rules' do
      expect(property.is_to_s(server)).to eq('{uid="slow-1", for="12h", condition="alert", 2 queries}')
      expect(property.should_to_s('uid' => 'x')).to eq('{uid="x", for=nil, condition=nil, 0 queries}')
      expect(property.is_to_s(:absent)).to eq(':absent')
    end
  end
end
