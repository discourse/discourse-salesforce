# frozen_string_literal: true

module DiscourseCrm
  class TopicReconciliationsController < ::Admin::AdminController
    requires_plugin Salesforce::PLUGIN_NAME
    include DiscourseCrm::GuidedSyncEndpoint

    def create
      attempt = DiscourseCrm::SyncAttempt.find(params[:id])
      remote_id = params[:remote_id]
      unless remote_id.nil? || remote_id.is_a?(String)
        raise Discourse::InvalidParameters.new(:remote_id)
      end
      resolver =
        (
          if attempt.provider == "hubspot"
            Hubspot::TicketReconciliation
          else
            Salesforce::CaseReconciliation
          end
        )
      result =
        resolver.resolve!(
          attempt,
          remote_id: remote_id&.strip,
          confirmed_absent: params[:confirmed_absent] == true,
        )
      if result == :ticket_missing
        render json: { message: I18n.t("discourse_crm.sync_activity.errors.hubspot_note_paused") }
      elsif result == :cleared
        render json: { message: I18n.t("discourse_crm.sync_activity.errors.topic_out_of_scope") }
      else
        head :ok
      end
    rescue Salesforce::CaseReconciliation::Conflict, Hubspot::TicketReconciliation::Conflict
      render json: {
               errors: [I18n.t("#{attempt.provider}.error.reconcile_conflict")],
             },
             status: :conflict
    rescue Salesforce::InvalidCredentials,
           Salesforce::InvalidApiResponse,
           Hubspot::InvalidCredentials,
           Hubspot::InvalidApiResponse,
           Faraday::Error,
           OpenSSL::PKey::RSAError => error
      render_connection_error(error, provider: attempt.provider)
    end
  end
end
