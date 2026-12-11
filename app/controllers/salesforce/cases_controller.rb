# frozen_string_literal: true

module Salesforce
  class CasesController < ::ApplicationController
    requires_login
    requires_plugin PLUGIN_NAME

    before_action { raise Discourse::NotFound unless SiteSetting.salesforce_enabled }

    before_action(only: :sync) { guardian.ensure_can_sync_salesforce_cases! }
    before_action(only: :destroy) { guardian.ensure_can_unlink_salesforce_cases! }

    def sync
      params.require(:topic_id)
      topic = Topic.find(params[:topic_id])
      guardian.ensure_can_see!(topic)

      begin
        salesforce_case = Case.sync!(topic, acting_user: current_user)
        if salesforce_case
          render_serialized(salesforce_case, CaseSerializer)
        else
          reason = topic.private_message? ? "case_private_message" : "case_waiting_for_contact"
          render json: {
                   error: I18n.t("discourse_crm.sync_activity.errors.#{reason}"),
                 },
                 status: :conflict
        end
      rescue Case::ConfigurationUnavailable
        render json: {
                 error: I18n.t("salesforce.error.case_configuration_unavailable"),
               },
               status: :conflict
      rescue Salesforce::LeadConversionReconciliationError
        render json: {
                 error: I18n.t("discourse_crm.sync_activity.errors.conversion"),
               },
               status: :conflict
      rescue Salesforce::AmbiguousEmailMatch => e
        render json: { error: e.message }, status: :unprocessable_content
      rescue CaseDelivery::Unconfirmed
        render json: {
                 error: I18n.t("discourse_crm.sync_activity.errors.case_unconfirmed"),
               },
               status: :unprocessable_entity
      rescue Salesforce::InvalidCredentials
        render json: {
                 error: I18n.t("salesforce.error.invalid_client_credentials"),
               },
               status: :bad_gateway
      rescue Salesforce::InvalidApiResponse => e
        render json: {
                 errors: [e.message.presence || I18n.t("salesforce.error.invalid_response")],
               },
               status: :unprocessable_content
      end
    end

    def destroy
      salesforce_case = Case.find(params[:id])
      guardian.ensure_can_see!(salesforce_case.topic)

      salesforce_case.unlink!
      head :no_content
    rescue Case::PendingReply
      render json: { errors: [I18n.t("salesforce.error.unlink_pending_reply")] }, status: :conflict
    end
  end
end
