#    Copyright 2015 Mirantis, Inc.
#
#    Licensed under the Apache License, Version 2.0 (the "License"); you may
#    not use this file except in compliance with the License. You may obtain
#    a copy of the License at
#
#         http://www.apache.org/licenses/LICENSE-2.0
#
#    Unless required by applicable law or agreed to in writing, software
#    distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
#    WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
#    License for the specific language governing permissions and limitations
#    under the License.
require 'json'

Puppet::Type.newtype(:grafana_dashboard) do
  @doc = 'Manage dashboards in Grafana'

  ensurable

  newparam(:title, namevar: true) do
    desc 'The title of the dashboard.'
  end

  newproperty(:content) do
    desc 'The JSON representation of the dashboard.'

    validate do |value|
      begin
        parsed = JSON.parse(value)
      rescue JSON::ParserError
        raise ArgumentError, 'Invalid JSON string for content'
      end
      uid = parsed.is_a?(Hash) ? parsed['uid'] : nil
      unless uid.nil? || uid.to_s =~ %r{\A[A-Za-z0-9_-]{1,40}\z}
        raise ArgumentError, format('Invalid dashboard uid %s (1-40 characters of A-Z, a-z, 0-9, - and _)', uid.inspect)
      end
    end

    munge do |value|
      JSON.parse(value)
    end

    # The server adds id and version on every save and the provider forces the
    # title to the resource title, so those are not differences. When the
    # desired content carries no uid, the server-assigned one is ignored too.
    def normalize(dashboard)
      normalized = dashboard.reject { |k, _| k == 'id' || k == 'version' }
      normalized['title'] = resource[:title]
      desired = should
      normalized.delete('uid') unless desired.is_a?(Hash) && desired.key?('uid')
      normalized
    end

    def insync?(is)
      return false unless is.is_a?(Hash) && should.is_a?(Hash)
      normalize(is) == normalize(should)
    end

    def summarize(value)
      return value.inspect unless value.is_a?(Hash)
      panels = value['panels'].is_a?(Array) ? value['panels'].length : 0
      format('{uid=%s, version=%s, %d panels}', value['uid'].inspect, value['version'].inspect, panels)
    end

    def is_to_s(value) # rubocop:disable Style/PredicateName
      summarize(value)
    end

    def should_to_s(value)
      summarize(value)
    end
  end

  newparam(:grafana_url) do
    desc 'The URL of the Grafana server'
    defaultto ''

    validate do |value|
      unless value =~ %r{^https?://}
        raise ArgumentError, format('%s is not a valid URL', value)
      end
    end
  end

  newparam(:grafana_user) do
    desc 'The username for the Grafana server (optional)'
  end

  newparam(:grafana_password) do
    desc 'The password for the Grafana server (optional)'
  end

  # rubocop:disable Style/SignalException
  validate do
    fail('content is required when ensure is present') if self[:ensure] == :present && self[:content].nil?
  end
  autorequire(:service) do
    'grafana-server'
  end
end
