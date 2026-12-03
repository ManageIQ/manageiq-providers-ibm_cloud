module ManageIQ::Providers::IbmCloud::PowerVirtualServers::ManagerMixin
  extend ActiveSupport::Concern

  def required_credential_fields(_type)
    [:auth_key]
  end

  def supported_auth_attributes
    %w[auth_key]
  end

  def connect(options = {})
    auth_key = authentication_key(options[:auth_type])
    token, power_iaas_service = self.class.raw_connect(auth_key, uid_ems)

    location = parse_crn(power_iaas_service["crn"])[:location]

    require "ibm_cloud_power"
    power_api_client = IbmCloudPower::ApiClient.new

    power_api_client.config.api_key   = auth_key
    power_api_client.config.scheme    = "https"
    power_api_client.config.host      = api_endpoint_url(location)
    power_api_client.config.logger    = $ibm_cloud_log
    power_api_client.config.debugging = Settings.log.level_ibm_cloud == "debug"

    power_api_client.default_headers["Crn"]           = power_iaas_service["crn"]
    power_api_client.default_headers["Authorization"] = "#{token.token_type} #{token.access_token}"

    if options[:service]
      api_klass = "IbmCloudPower::#{options[:service]}".safe_constantize
      raise ArgumentError, _("Unknown target API set: '%{service_type}'") % {:service_type => options[:service]} if api_klass.nil?

      api_klass.new(power_api_client)
    else
      power_api_client
    end
  end

  def api_endpoint_url(location)
    region = location.sub(/-*\d+$/, '')   # e.g. 'syd04' -> 'syd'; 'eu-de-2' -> 'eu-de'
    ManageIQ::Providers::IbmCloud::PowerVirtualServers::Regions.regions[region][:hostname]
  end

  def verify_credentials(_auth_type = nil, options = {})
    connect(options)

    # Add/Edit through the API do not go through the class-level verify_credentials, so the
    # Monitoring region is also validated here, which runs after save on an ems_operations worker.
    monitoring_guid = endpoints.detect { |ep| ep.role == "metrics" }&.options&.dig("monitoring_instance_id")
    if monitoring_guid.present?
      token, power_iaas_service = self.class.raw_connect(authentication_key(options[:auth_type]), uid_ems)
      self.class.validate_monitoring_region(token, power_iaas_service, monitoring_guid)
    end

    true
  end

  def pcloud_tenant_id(connection = nil)
    connection ||= connect
    parse_crn(connection.default_headers["Crn"])[:scope].split("/").last
  end

  def pcloud_location(connection = nil)
    connection ||= connect
    parse_crn(connection.default_headers["Crn"])[:location]
  end

  def pcloud_crn(connection = nil)
    connection ||= connect
    parse_crn(connection.default_headers["Crn"])
  end

  private

  def parse_crn(crn)
    crn, version, cname, ctype, service_name, location, scope, service_instance, resource_type, resource = crn.split(":")

    {
      :crn              => crn,
      :version          => version,
      :cname            => cname,
      :cype             => ctype,
      :service_name     => service_name,
      :location         => location,
      :scope            => scope,
      :service_instance => service_instance,
      :resource_type    => resource_type,
      :resource         => resource
    }
  end

  module ClassMethods
    def params_for_create
      {
        :fields => [
          {
            :component => 'sub-form',
            :id        => 'endpoints-subform',
            :name      => 'endpoints-subform',
            :title     => _("Endpoints"),
            :fields    => [
              :component => 'tabs',
              :name      => 'tabs',
              :fields    => [
                {
                  :component => 'tab-item',
                  :id        => 'default-tab',
                  :name      => 'default-tab',
                  :title     => _('Default'),
                  :fields    => [
                    {
                      :component              => 'validate-provider-credentials',
                      :id                     => 'endpoints.default.valid',
                      :name                   => 'endpoints.default.valid',
                      :skipSubmit             => true,
                      :isRequired             => true,
                      :validationDependencies => %w[type zone_id uid_ems endpoints.metrics.options.monitoring_instance_id],
                      :fields                 => [
                        {
                          :component  => "password-field",
                          :name       => "authentications.default.auth_key",
                          :id         => "authentications.default.auth_key",
                          :label      => _("IBM Cloud API Key"),
                          :type       => "password",
                          :isRequired => true,
                          :validate   => [{:type => "required"}]
                        },
                        {
                          :component  => "text-field",
                          :name       => "uid_ems",
                          :id         => "uid_ems",
                          :label      => _("PowerVS Service GUID"),
                          :isRequired => true,
                          :validate   => [{:type => "required"}],
                        }
                      ]
                    }
                  ]
                },
                {
                  :component => 'tab-item',
                  :id        => 'metrics-tab',
                  :name      => 'metrics-tab',
                  :title     => _('Metrics'),
                  :fields    => [
                    {
                      :component    => 'protocol-selector',
                      :id           => 'metrics_selection',
                      :name         => 'metrics_selection',
                      :skipSubmit   => true,
                      :initialValue => 'none',
                      :label        => _('Type'),
                      :options      => [
                        {
                          :label => _('Disabled'),
                          :value => 'none',
                        },
                        {
                          :label => _('Enabled'),
                          :value => 'enable_metrics',
                          :pivot => 'endpoints.metrics.options.monitoring_instance_id',
                        },
                      ],
                    },
                    {
                      :component              => 'password-field',
                      :id                     => 'endpoints.metrics.options.monitoring_instance_id',
                      :name                   => 'endpoints.metrics.options.monitoring_instance_id',
                      :label                  => _('IBM Cloud Monitoring Instance GUID'),
                      :helperText             => _('Found under Observability > Monitoring in the IBM Cloud console. The Monitoring instance must be in the same region as this PowerVS workspace and configured to receive IBM Power Virtual Server metrics.'),
                      :validationDependencies => %w[type zone_id metrics_selection],
                      :isRequired             => true,
                      :condition              => {
                        :when => 'metrics_selection',
                        :is   => 'enable_metrics',
                      },
                    },
                  ]
                },
              ]
            ]
          }
        ]
      }.freeze
    end

    def verify_credentials(args)
      pcloud_guid = args["uid_ems"]
      auth_key   = args.dig("authentications", "default", "auth_key")
      auth_key   = ManageIQ::Password.try_decrypt(auth_key)
      auth_key ||= find(args["id"]).authentication_token('default')

      token, power_iaas_service = raw_connect(auth_key, pcloud_guid)
      monitoring_guid = args.dig("endpoints", "metrics", "options", "monitoring_instance_id")
      validate_monitoring_region(token, power_iaas_service, monitoring_guid) if monitoring_guid.present?
      true
    end

    # The IBM Cloud Monitoring instance must live in the same region as the PowerVS workspace.
    def validate_monitoring_region(token, power_iaas_service, monitoring_guid)
      require "ibm_cloud_resource_controller"
      authenticator = IbmCloudResourceController::Authenticators::BearerTokenAuthenticator.new(:bearer_token => token.access_token)
      resource_controller_api = IbmCloudResourceController::ResourceControllerV2.new(:authenticator => authenticator)

      begin
        monitoring_instance = resource_controller_api.get_resource_instance(:id => monitoring_guid).result
      rescue IbmCloudResourceController::ApiException => err
        _log.error("Monitoring instance lookup failed: #{err.code} #{err.error}")
        raise MiqException::MiqInvalidCredentialsError, err.error
      end

      # PowerVS location e.g. 'lon04' -> 'lon' -> Monitoring region 'eu-gb'
      pvs_location        = power_iaas_service["crn"].split(":")[5]
      expected_region     = ManageIQ::Providers::IbmCloud::PowerVirtualServers::Regions.regions.dig(pvs_location.sub(/-*\d+$/, ''), :monitoring_endpoint)
      monitoring_location = monitoring_instance["crn"].split(":")[5]

      return if expected_region && expected_region == monitoring_location

      _log.error("Monitoring instance region '#{monitoring_location}' does not match PowerVS location '#{pvs_location}'")
      raise MiqException::MiqInvalidCredentialsError, _("The Monitoring instance must be in the same region as this PowerVS workspace and configured to receive IBM PowerVS metrics.")
    end

    def raw_connect(api_key, pcloud_guid)
      if api_key.blank? || pcloud_guid.blank?
        raise MiqException::MiqInvalidCredentialsError, _("Missing credentials")
      end

      require "ibm_cloud_iam"
      iam_token_api = IbmCloudIam::TokenOperationsApi.new

      begin
        token = iam_token_api.get_token_api_key("urn:ibm:params:oauth:grant-type:apikey", api_key)
      rescue IbmCloudIam::ApiError => err
        error_message = JSON.parse(err.response_body)["message"]
        _log.error("IAM authentication failed: #{err.code} #{error_message}")
        raise MiqException::MiqInvalidCredentialsError, "IAM authentication failed"
      end

      require "ibm_cloud_resource_controller"
      authenticator = IbmCloudResourceController::Authenticators::BearerTokenAuthenticator.new(:bearer_token => token.access_token)
      resource_controller_api = IbmCloudResourceController::ResourceControllerV2.new(:authenticator => authenticator)

      begin
        power_iaas_service = resource_controller_api.get_resource_instance(:id => pcloud_guid).result
      rescue IbmCloudResourceController::ApiException => err
        _log.error("GUID resource lookup failed: #{err.code} #{err.error}")
        raise MiqException::MiqInvalidCredentialsError, err.error
      end

      [token, power_iaas_service]
    end
  end
end
