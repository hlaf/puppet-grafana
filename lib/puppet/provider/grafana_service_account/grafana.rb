# REST provider for grafana_service_account.
#
# Idempotency is by NAME (resolved through the search endpoint) plus a single
# scalar `role` property -- deliberately NOT a whole-object round-trip, which is
# what makes grafana_dashboard non-idempotent (PUPINF-328).
#
# Verbs -> endpoints (Grafana 10.2):
#   exists?    GET    /api/serviceaccounts/search?query=<name>
#   create     POST   /api/serviceaccounts        {"name","role"}
#   role=      PATCH  /api/serviceaccounts/:id     {"role"}
#   destroy    DELETE /api/serviceaccounts/:id
#
# Ruby-1.8 / Puppet-3 safe; no keyword args in method defs (JRuby 1.7.26 gate).
require 'json'

require File.expand_path(File.join(File.dirname(__FILE__), '..', 'grafana'))

Puppet::Type.type(:grafana_service_account).provide(:grafana, parent: Puppet::Provider::Grafana) do
  desc 'Support for Grafana service accounts'

  defaultfor kernel: 'Linux'

  # Resolve the service account by EXACT name via the search endpoint. Returns
  # a normalized hash {id, name, role} or nil. Refuses to guess when more than
  # one exact-name match exists (surface ambiguity rather than mis-target a
  # later PATCH/DELETE).
  def service_account
    unless @service_account
      response = send_request('GET', '/api/serviceaccounts/search', nil, 'query' => resource[:name])
      if response.code != '200'
        raise format('Failed to search service accounts (HTTP response: %s/%s)', response.code, response.body)
      end

      begin
        result = JSON.parse(response.body)
      rescue JSON::ParserError
        raise format('Failed to parse response: %s', response.body)
      end

      accounts = result['serviceAccounts'] || []
      matches = accounts.select { |x| x['name'] == resource[:name] }
      if matches.length > 1
        raise format('Found %d service accounts named %s; refusing to guess', matches.length, resource[:name])
      end

      account = matches.first
      @service_account = account.nil? ? nil : { id: account['id'], name: account['name'], role: account['role'] }
    end
    @service_account
  end

  attr_writer :service_account

  def role
    service_account[:role]
  end

  def role=(value)
    response = send_request('PATCH', format('/api/serviceaccounts/%s', service_account[:id]), 'role' => value)
    if response.code != '200'
      raise format('Failed to update service account %s (HTTP response: %s/%s)', resource[:name], response.code, response.body)
    end
    self.service_account = nil
  end

  def create
    data = { 'name' => resource[:name], 'role' => resource[:role] }
    response = send_request('POST', '/api/serviceaccounts', data)
    unless %w[200 201].include?(response.code)
      raise format('Failed to create service account %s (HTTP response: %s/%s)', resource[:name], response.code, response.body)
    end
    self.service_account = nil
  end

  def destroy
    response = send_request('DELETE', format('/api/serviceaccounts/%s', service_account[:id]))
    if response.code != '200'
      raise format('Failed to delete service account %s (HTTP response: %s/%s)', resource[:name], response.code, response.body)
    end
    self.service_account = nil
  end

  def exists?
    !service_account.nil?
  end
end
