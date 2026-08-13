# Manage Grafana service accounts (Grafana 10.2+ replacement for API keys).
#
# The service-account OBJECT is managed here; tokens are deliberately NOT
# modelled -- they are minted once, out of band, and stored in a secret
# manager. See INFRA-2675.
#
# Kept Ruby-1.8 / Puppet-3 safe and free of keyword-args-in-def so it parses
# under the puppetserver JRuby 1.7.26 syntax gate. Patterned on
# grafana_datasource.
Puppet::Type.newtype(:grafana_service_account) do
  @doc = 'Manage service accounts in Grafana'

  ensurable

  newparam(:name, namevar: true) do
    desc 'The name of the service account.'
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

  newparam(:org_id) do
    desc 'The Grafana organization id the service account belongs to (optional)'
  end

  newproperty(:role) do
    desc 'The Grafana role granted to the service account. One of Viewer, Editor, Admin.'
    newvalues('Viewer', 'Editor', 'Admin')
    defaultto 'Viewer'
    munge { |value| value.to_s }
  end

  autorequire(:service) do
    'grafana-server'
  end
end
