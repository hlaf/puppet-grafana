# Copyright 2015 Mirantis, Inc.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
require 'spec_helper'

describe Puppet::Type.type(:grafana_dashboard) do
  let(:gdashboard) do
    described_class.new name: 'foo', grafana_url: 'http://example.com/', content: '{}', ensure: :present
  end
  context 'when setting parameters' do
    it "fails if grafana_url isn't HTTP-based" do
      expect do
        described_class.new name: 'foo', grafana_url: 'example.com', content: '{}', ensure: :present
      end.to raise_error(Puppet::Error, %r{not a valid URL})
    end

    it "fails if content isn't provided" do
      expect do
        described_class.new name: 'foo', grafana_url: 'http://example.com', ensure: :present
      end.to raise_error(Puppet::Error, %r{content is required})
    end

    it "fails if content isn't JSON" do
      expect do
        described_class.new name: 'foo', grafana_url: 'http://example.com/', content: '{invalid', ensure: :present
      end.to raise_error(Puppet::Error, %r{Invalid JSON})
    end

    # rubocop:disable RSpec/MultipleExpectations
    it 'accepts valid parameters' do
      expect(gdashboard[:name]).to eq('foo')
      expect(gdashboard[:grafana_url]).to eq('http://example.com/')
      expect(gdashboard[:content]).to eq({})
    end
    it 'autorequires the grafana-server for proper ordering' do
      catalog = Puppet::Resource::Catalog.new
      service = Puppet::Type.type(:service).new(name: 'grafana-server')
      catalog.add_resource service
      catalog.add_resource gdashboard

      relationship = gdashboard.autorequire.find do |rel|
        (rel.source.to_s == 'Service[grafana-server]') && (rel.target.to_s == gdashboard.to_s)
      end
      expect(relationship).to be_a Puppet::Relationship
    end
    it 'does not autorequire the service it is not managed' do
      catalog = Puppet::Resource::Catalog.new
      catalog.add_resource gdashboard
      expect(gdashboard.autorequire).to be_empty
    end

    it 'accepts a well-formed uid' do
      expect do
        described_class.new name: 'foo', grafana_url: 'http://example.com/', content: '{"uid":"a5768e29-08c7_X"}', ensure: :present
      end.not_to raise_error
    end

    it 'rejects a uid that could not be a path segment' do
      expect do
        described_class.new name: 'foo', grafana_url: 'http://example.com/', content: '{"uid":"../admin"}', ensure: :present
      end.to raise_error(Puppet::Error, %r{Invalid dashboard uid})
    end

    it 'rejects a uid longer than 40 characters' do
      expect do
        described_class.new name: 'foo', grafana_url: 'http://example.com/', content: { 'uid' => 'a' * 41 }.to_json, ensure: :present
      end.to raise_error(Puppet::Error, %r{Invalid dashboard uid})
    end
  end

  describe 'content comparison' do
    let(:desired) { { 'uid' => 'perf-1', 'title' => 'ignored', 'panels' => [{ 'id' => 2 }] } }
    let(:dashboard) do
      described_class.new name: 'Performance', grafana_url: 'http://example.com/', content: desired.to_json, ensure: :present
    end
    let(:property) { dashboard.property(:content) }

    it 'ignores the keys the server adds and the title the provider forces' do
      server = { 'id' => 9, 'version' => 4, 'uid' => 'perf-1', 'title' => 'Performance', 'panels' => [{ 'id' => 2 }] }
      expect(property.insync?(server)).to be true
    end

    it 'detects a changed panel' do
      server = { 'id' => 9, 'version' => 4, 'uid' => 'perf-1', 'title' => 'Performance', 'panels' => [{ 'id' => 3 }] }
      expect(property.insync?(server)).to be false
    end

    it 'detects a different uid' do
      server = { 'id' => 9, 'version' => 4, 'uid' => 'perf-2', 'title' => 'Performance', 'panels' => [{ 'id' => 2 }] }
      expect(property.insync?(server)).to be false
    end

    it 'is not in sync with a missing dashboard' do
      expect(property.insync?(nil)).to be false
    end

    context 'when the desired content has no uid' do
      let(:desired) { { 'panels' => [] } }

      it 'ignores the uid the server assigned' do
        expect(property.insync?('id' => 1, 'version' => 1, 'uid' => 'gen', 'title' => 'Performance', 'panels' => [])).to be true
      end
    end

    it 'summarizes values instead of dumping whole dashboards' do
      server = { 'id' => 9, 'version' => 4, 'uid' => 'perf-1', 'panels' => [{}, {}] }
      expect(property.is_to_s(server)).to eq('{uid="perf-1", version=4, 2 panels}')
      expect(property.should_to_s(desired)).to eq('{uid="perf-1", version=nil, 1 panels}')
      expect(property.is_to_s('uid' => 'x')).to eq('{uid="x", version=nil, 0 panels}')
      expect(property.is_to_s(:absent)).to eq(':absent')
    end
  end
end
