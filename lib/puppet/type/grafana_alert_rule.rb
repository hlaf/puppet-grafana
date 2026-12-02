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

Puppet::Type.newtype(:grafana_alert_rule) do
  @doc = <<-DOC
    Manage a Grafana-managed alert rule through the alerting provisioning API
    (Grafana 9 and later). The content is the rule in the shape that API reads
    and writes: uid, folderUID, ruleGroup, condition, data, noDataState,
    execErrState, for, annotations, labels and isPaused. The rule group must
    already exist or is created with Grafana's default evaluation interval.

    A rule saved through this API is marked as provisioned, so the Grafana UI
    no longer lets anyone edit it by hand.
  DOC

  ensurable

  newparam(:title, namevar: true) do
    desc 'The title of the alert rule.'
  end

  newproperty(:content) do
    desc 'The JSON representation of the alert rule.'

    validate do |value|
      begin
        parsed = JSON.parse(value)
      rescue JSON::ParserError
        raise ArgumentError, 'Invalid JSON string for content'
      end
      raise ArgumentError, 'The alert rule content must be a JSON object' unless parsed.is_a?(Hash)

      missing = %w[uid folderUID ruleGroup condition data].reject { |key| parsed.key?(key) }
      raise ArgumentError, format('The alert rule content lacks %s', missing.join(', ')) unless missing.empty?

      uid = parsed['uid']
      unless uid.to_s =~ %r{\A[A-Za-z0-9_-]{1,40}\z}
        raise ArgumentError, format('Invalid alert rule uid %s (1-40 characters of A-Z, a-z, 0-9, - and _)', uid.inspect)
      end
      raise ArgumentError, 'The alert rule data must be a list of queries' unless parsed['data'].is_a?(Array)
    end

    munge do |value|
      JSON.parse(value)
    end

    def server_owned_keys
      %w[id orgID updated provenance]
    end

    # Milliseconds per unit of a Prometheus-style duration, the form Grafana
    # reads and writes for `for`.
    def duration_units
      { 'ms' => 1, 's' => 1000, 'm' => 60_000, 'h' => 3_600_000, 'd' => 86_400_000,
        'w' => 604_800_000, 'y' => 31_536_000_000 }
    end

    # Grafana stores a duration in its own canonical spelling (7d comes back as
    # 1w, 90m as 1h30m), so durations are compared by length, not by text.
    def duration_ms(value)
      text = value.to_s
      return value unless text =~ %r{\A(\d+(ms|[ywdhms]))+\z}

      total = 0
      text.scan(%r{(\d+)(ms|[ywdhms])}) { |count, unit| total += count.to_i * duration_units[unit] }
      total
    end

    # Grafana fills these into every stored query when they are absent.
    def normalize_query(query)
      return query unless query.is_a?(Hash)

      normalized = { 'queryType' => '' }.merge(query)
      model = query['model']
      normalized['model'] = { 'intervalMs' => 1000, 'maxDataPoints' => 43_200 }.merge(model) if model.is_a?(Hash)
      normalized
    end

    # The server adds id, orgID, updated and provenance, drops empty label and
    # annotation maps, fills query defaults and respells durations. None of
    # that is a difference; the title is the resource title.
    def normalize(rule)
      normalized = rule.reject { |key, _| server_owned_keys.include?(key) }
      normalized['title'] = resource[:title]
      %w[labels annotations].each do |key|
        normalized.delete(key) if normalized[key].is_a?(Hash) && normalized[key].empty?
      end
      normalized['for'] = '0s' unless normalized.key?('for')
      normalized['for'] = duration_ms(normalized['for'])
      normalized['isPaused'] = false unless normalized.key?('isPaused')
      normalized['data'] = normalized['data'].map { |query| normalize_query(query) } if normalized['data'].is_a?(Array)
      normalized
    end

    def insync?(is)
      return false unless is.is_a?(Hash) && should.is_a?(Hash)
      normalize(is) == normalize(should)
    end

    def summarize(value)
      return value.inspect unless value.is_a?(Hash)
      queries = value['data'].is_a?(Array) ? value['data'].length : 0
      format('{uid=%s, for=%s, condition=%s, %d queries}', value['uid'].inspect, value['for'].inspect,
             value['condition'].inspect, queries)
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
    desc 'The username for the Grafana server'
  end

  newparam(:grafana_password) do
    desc 'The password for the Grafana server'
  end

  # rubocop:disable Style/SignalException
  validate do
    fail('content is required when ensure is present') if self[:ensure] == :present && self[:content].nil?
  end
  autorequire(:service) do
    'grafana-server'
  end
end
