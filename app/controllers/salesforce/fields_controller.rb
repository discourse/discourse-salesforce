# frozen_string_literal: true

module Salesforce
  class FieldsController < ::Admin::AdminController
    requires_plugin PLUGIN_NAME
    include DiscourseCrm::GuidedSyncEndpoint

    rescue_from Salesforce::InvalidCredentials,
                Salesforce::InvalidApiResponse,
                Faraday::Error,
                OpenSSL::PKey::RSAError do |error|
      render_connection_error(error, provider: "salesforce")
    end

    def topic_access
      raise Discourse::NotFound unless SyncProvider.enabled?
      SyncAccess.check_topics!(
        create_contact: params.fetch(:create_contact) { params[:create_case_contact] } == "true",
        convert_lead: params[:convert_lead] == "true",
      )
      head :no_content
    end

    def index
      raise Discourse::NotFound unless SyncProvider.enabled?
      object = params.require(:object)
      inbound = params[:direction] == "inbound"
      flow = inbound ? InboundUsersFlow : OutboundUsersFlow
      raise Discourse::InvalidParameters.new(:object) if flow.objects.exclude?(object)

      api = Api.new
      begin
        metadata = api.describe(object, refresh: true)
      rescue InvalidApiResponse => error
        raise unless error.object_unavailable?
        requirements =
          inbound ? %w[pull_object pull_fields] : %w[push_object push_email push_fields]
        raise SyncAccess.permission_error(
                I18n.t("salesforce.access.fields_unavailable", object_name: object),
                api:,
                guidance:
                  I18n.t("salesforce.access.object_settings", object_name: object.pluralize),
                requirements:
                  requirements.map { |key| { text: I18n.t("salesforce.access.#{key}") } },
              )
      end
      warnings = SyncAccess.warnings(api, object, metadata, inbound:)
      if inbound
        render json: {
                 access_warnings: warnings,
                 fields: InboundUsersFlow.with_source_types(Api.readable_fields(metadata)),
                 destinations: DiscourseCrm::UserSyncDestinations.all,
               }
      else
        render json: {
                 access_warnings: warnings,
                 fields: Api.writable_fields(metadata),
                 custom_sources: DiscourseCrm::UserSyncSources.custom_sources,
               }
      end
    end
  end
end
