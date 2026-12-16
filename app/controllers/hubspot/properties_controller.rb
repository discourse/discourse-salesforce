# frozen_string_literal: true

module ::Hubspot
  class PropertiesController < ::Admin::AdminController
    requires_plugin ::Salesforce::PLUGIN_NAME

    include DiscourseCrm::GuidedSyncEndpoint

    def topic_access
      raise Discourse::NotFound unless SyncProvider.enabled?
      OutboundTopicsFlow.check_access!(create_contact: params[:create_contact] == "true")
      head :no_content
    rescue InvalidCredentials, InvalidApiResponse, Faraday::Error => error
      render_connection_error(error, provider: "hubspot")
    end

    def index
      raise Discourse::NotFound unless SyncProvider.enabled?
      object = params.require(:object)
      raise Discourse::InvalidParameters.new(:object) unless Api::OBJECT_PATHS.key?(object)

      refresh = params[:refresh] == "true"
      api = Api.new(refresh_token_info: true)
      missing = missing_scopes(api, object)
      payload = {
        properties: InboundUsersFlow.pull_fields(object, api:, refresh:),
        access_warnings: Array(access_warning(missing)),
      }
      if object == "contact"
        payload[:fields] = api.cached_writable_fields(object)
        payload[:custom_sources] = DiscourseCrm::UserSyncSources.custom_sources
        payload[:destinations] = DiscourseCrm::UserSyncDestinations.all
      end
      render json: payload
    rescue InvalidCredentials, InvalidApiResponse, Faraday::Error => error
      if api && error.is_a?(InvalidApiResponse) && error.status == 403
        DiscourseCrm::ConnectionError.log(error, operation: action_name, provider: "hubspot")
        guidance = missing.present? ? "grant_scopes" : "check_properties"
        raise DiscourseCrm::PermissionError.new(
                I18n.t("hubspot.access.#{object}_fields_unavailable"),
                guidance: I18n.t("hubspot.access.#{guidance}"),
                requirements: Array(missing).map { |scope| { text: scope, code: true } },
              )
      else
        render_connection_error(error, provider: "hubspot")
      end
    end

    private

    def missing_scopes(api, object)
      return unless api.scopes.is_a?(Array)
      required = ["crm.objects.#{Api::OBJECT_PATHS.fetch(object)}.read"]
      if object == "contact" && params[:direction] != "inbound"
        required << "crm.objects.contacts.write"
      end
      required - api.scopes
    end

    def access_warning(missing)
      return I18n.t("hubspot.access.unverified") if missing.nil?
      I18n.t("hubspot.access.missing", scopes: missing.join(", ")) if missing.present?
    end
  end
end
