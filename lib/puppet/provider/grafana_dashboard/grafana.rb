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
#
# REST provider for grafana_dashboard, keyed on the dashboard UID.
#
# The slug endpoint (/api/dashboards/db/<slug>) no longer exists in current
# Grafana releases, so every read, update and delete goes through
# /api/dashboards/uid/<uid>. The UID comes from the desired content; when the
# content carries none, an exact title match in the General folder is used.
#
# Verbs -> endpoints:
#   exists?/content  GET    /api/dashboards/uid/:uid   (404 = absent)
#   title fallback   GET    /api/search?type=dash-db&query=<title>
#   create/content=  POST   /api/dashboards/db         {"dashboard", "overwrite": true}
#   destroy          DELETE /api/dashboards/uid/:uid
#
# Comparison (the type's insync?) ignores the keys the server adds on every
# save (id, version), so a converged dashboard reports no change.
#
# A save with overwrite=true and a title that another dashboard in the same
# folder already uses silently overwrites THAT dashboard and ignores the UID
# that was sent. Every save therefore checks for such a collision first and
# refuses, and verifies the UID the server reports back.
#
# Ruby-1.8 / Puppet-3 safe; no keyword args in method defs.
require 'json'

require File.expand_path(File.join(File.dirname(__FILE__), '..', 'grafana'))

Puppet::Type.type(:grafana_dashboard).provide(:grafana, parent: Puppet::Provider::Grafana) do
  desc 'Support for Grafana dashboards stored into Grafana'

  defaultfor kernel: 'Linux'

  def parse_body(response)
    JSON.parse(response.body)
  rescue JSON::ParserError
    raise format('Failed to parse response: %s', response.body)
  end

  # The UID declared in the desired content, or nil.
  def desired_uid
    content = resource[:content]
    return nil unless content.is_a?(Hash)
    content['uid']
  end

  # Dashboards in the General folder whose title is exactly the resource title.
  def general_folder_title_matches
    response = send_request('GET', '/api/search', nil, 'type' => 'dash-db', 'query' => resource[:title])
    if response.code != '200'
      raise format('Failed to search dashboards (HTTP response: %s/%s)', response.code, response.body)
    end

    results = parse_body(response)
    results = [] unless results.is_a?(Array)
    results.select do |x|
      folder = x['folderUid']
      x['title'] == resource[:title] && (folder.nil? || folder == '')
    end
  end

  def lookup_uid
    uid = desired_uid
    return uid unless uid.nil?

    matches = general_folder_title_matches
    if matches.length > 1
      raise format('Found %d dashboards titled %s; refusing to guess', matches.length, resource[:title])
    end
    return nil if matches.empty?
    matches.first['uid']
  end

  # The server-side dashboard (a Hash), or nil when it does not exist. Cached
  # for the life of the provider instance; a save or delete clears it.
  def dashboard
    unless @dashboard_fetched
      @dashboard = fetch_dashboard(lookup_uid)
      @dashboard_fetched = true
    end
    @dashboard
  end

  def fetch_dashboard(uid)
    return nil if uid.nil?

    response = send_request('GET', format('/api/dashboards/uid/%s', uid))
    return nil if response.code == '404'
    if response.code != '200'
      raise format('Failed to retrieve dashboard %s (HTTP response: %s/%s)', resource[:title], response.code, response.body)
    end
    parse_body(response)['dashboard']
  end

  def forget_dashboard
    @dashboard_fetched = false
    @dashboard = nil
  end

  def refuse_title_collision(uid)
    others = general_folder_title_matches.reject { |x| !uid.nil? && x['uid'] == uid }
    return if others.empty?

    uids = others.map { |x| x['uid'] }.join(', ')
    raise format('Dashboard title %s is already used by uid %s in the General folder; refusing to overwrite a different dashboard',
                 resource[:title], uids)
  end

  def save_dashboard(content)
    uid = content['uid']
    uid = dashboard['uid'] if uid.nil? && !dashboard.nil?
    refuse_title_collision(uid)

    body = content.reject { |k, _| k == 'id' || k == 'version' }
    body['title'] = resource[:title]
    body['uid'] = uid unless uid.nil?
    data = { 'dashboard' => body, 'overwrite' => true, 'message' => 'Managed by Puppet' }

    response = send_request('POST', '/api/dashboards/db', data)
    if response.code != '200'
      raise format('Failed to save dashboard %s (HTTP response: %s/%s)', resource[:title], response.code, response.body)
    end

    saved = parse_body(response)
    if !uid.nil? && saved['uid'] != uid
      raise format('Grafana saved dashboard %s under uid %s instead of %s', resource[:title], saved['uid'], uid)
    end
    forget_dashboard
  end

  def content
    dashboard
  end

  def content=(value)
    save_dashboard(value)
  end

  def create
    save_dashboard(resource[:content])
  end

  def destroy
    uid = dashboard['uid']
    response = send_request('DELETE', format('/api/dashboards/uid/%s', uid))
    if response.code != '200'
      raise format('Failed to delete dashboard %s (HTTP response: %s/%s)', resource[:title], response.code, response.body)
    end
    forget_dashboard
  end

  def exists?
    !dashboard.nil?
  end
end
