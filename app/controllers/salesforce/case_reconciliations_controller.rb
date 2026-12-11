# frozen_string_literal: true

module Salesforce
  class CaseReconciliationsController < ::Admin::AdminController
    requires_plugin PLUGIN_NAME
    include DiscourseCrm::GuidedSyncEndpoint

    def create
      attempt = DiscourseCrm::SyncAttempt.find(params[:id])
      remote_id = params[:remote_id]
      unless remote_id.nil? || remote_id.is_a?(String)
        raise Discourse::InvalidParameters.new(:remote_id)
      end
      result =
        CaseReconciliation.resolve!(
          attempt,
          remote_id: remote_id&.strip,
          confirmed_absent: params[:confirmed_absent] == true,
        )
      if result == :cleared
        render json: { message: I18n.t("discourse_crm.sync_activity.errors.topic_out_of_scope") }
      else
        head :ok
      end
    rescue CaseReconciliation::Conflict
      render json: { errors: [I18n.t("salesforce.error.reconcile_conflict")] }, status: :conflict
    rescue Salesforce::InvalidCredentials,
           Salesforce::InvalidApiResponse,
           Faraday::Error,
           OpenSSL::PKey::RSAError => error
      render_connection_error(error, provider: "salesforce")
    end
  end
end
