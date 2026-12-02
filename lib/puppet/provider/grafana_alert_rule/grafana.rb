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
#
# REST provider for grafana_alert_rule, keyed on the rule UID, through the
# alerting provisioning API.
#
# Verbs -> endpoints:
#   exists?/content  GET    /api/v1/provisioning/alert-rules/:uid   (404 = absent)
#   title lookup     GET    /api/v1/provisioning/alert-rules        (absent without content)
#   create           POST   /api/v1/provisioning/alert-rules
#   content=         PUT    /api/v1/provisioning/alert-rules/:uid
#   destroy          DELETE /api/v1/provisioning/alert-rules/:uid
#
# Grafana accepts a rule whose folder or datasource does not exist. A rule
# saved into a missing folder disappears from the UI, and one that names a
# missing datasource fails only when it is evaluated. Every save therefore
# checks both first.
#
# Ruby-1.8 / Puppet-3 safe; no keyword args in method defs.
require 'json'

require File.expand_path(File.join(File.dirname(__FILE__), '..', 'grafana'))

Puppet::Type.type(:grafana_alert_rule).provide(:grafana, parent: Puppet::Provider::Grafana) do
  desc 'Support for Grafana-managed alert rules, through the alerting provisioning API'

  defaultfor kernel: 'Linux'

  def rules_path
    '/api/v1/provisioning/alert-rules'
  end

  def rule_path(uid)
    format('%s/%s', rules_path, uid)
  end

  def parse_body(response)
    JSON.parse(response.body)
  rescue JSON::ParserError
    raise format('Failed to parse response: %s', response.body)
  end

  def desired_uid
    content = resource[:content]
    return nil unless content.is_a?(Hash)
    content['uid']
  end

  # Without content (ensure => absent) the rule is found by its exact title.
  def lookup_uid
    uid = desired_uid
    return uid unless uid.nil?

    response = send_request('GET', rules_path)
    if response.code != '200'
      raise format('Failed to list alert rules (HTTP response: %s/%s)', response.code, response.body)
    end

    rules = parse_body(response)
    rules = [] unless rules.is_a?(Array)
    matches = rules.reject { |x| x['title'] != resource[:title] }
    if matches.length > 1
      raise format('Found %d alert rules titled %s; refusing to guess', matches.length, resource[:title])
    end
    return nil if matches.empty?
    matches.first['uid']
  end

  # The server-side rule (a Hash), or nil when it does not exist. Cached for
  # the life of the provider instance; a save or delete clears it.
  def rule
    unless @rule_fetched
      @rule = fetch_rule(lookup_uid)
      @rule_fetched = true
    end
    @rule
  end

  def fetch_rule(uid)
    return nil if uid.nil?

    response = send_request('GET', rule_path(uid))
    return nil if response.code == '404'
    if response.code != '200'
      raise format('Failed to retrieve alert rule %s (HTTP response: %s/%s)', resource[:title], response.code, response.body)
    end
    parse_body(response)
  end

  def forget_rule
    @rule_fetched = false
    @rule = nil
  end

  def require_found(path, what)
    response = send_request('GET', path)
    return if response.code == '200'
    raise format('Alert rule %s refers to %s, which Grafana cannot find (HTTP response: %s/%s)',
                 resource[:title], what, response.code, response.body)
  end

  def check_references(content)
    require_found(format('/api/folders/%s', content['folderUID']), format('folder %s', content['folderUID']))

    datasources = []
    content['data'].each do |query|
      uid = query['datasourceUid']
      datasources << uid unless uid == '__expr__' || datasources.include?(uid)
    end
    datasources.each do |uid|
      require_found(format('/api/datasources/uid/%s', uid), format('datasource %s', uid))
    end
  end

  def save_rule(content)
    check_references(content)

    body = content.reject { |key, _| %w[id orgID updated provenance].include?(key) }
    body['title'] = resource[:title]
    uid = body['uid']

    if rule.nil?
      response = send_request('POST', rules_path, body)
      expected = '201'
    else
      response = send_request('PUT', rule_path(uid), body)
      expected = '200'
    end
    if response.code != expected
      raise format('Failed to save alert rule %s (HTTP response: %s/%s)', resource[:title], response.code, response.body)
    end

    saved = parse_body(response)
    if saved['uid'] != uid
      raise format('Grafana saved alert rule %s under uid %s instead of %s', resource[:title], saved['uid'], uid)
    end
    forget_rule
  end

  def content
    rule
  end

  def content=(value)
    save_rule(value)
  end

  def create
    save_rule(resource[:content])
  end

  def destroy
    response = send_request('DELETE', rule_path(rule['uid']))
    unless response.code == '204' || response.code == '200'
      raise format('Failed to delete alert rule %s (HTTP response: %s/%s)', resource[:title], response.code, response.body)
    end
    forget_rule
  end

  def exists?
    !rule.nil?
  end
end
