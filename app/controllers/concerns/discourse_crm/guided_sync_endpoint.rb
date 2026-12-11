# frozen_string_literal: true

module DiscourseCrm
  module GuidedSyncEndpoint
    extend ActiveSupport::Concern

    included do
      prepend_before_action :ensure_configurations_enabled
      rescue_from DiscourseCrm::PermissionError do |error|
        render json: {
                 errors: [error.message],
                 error_type: "permissions",
                 skip_error_prefix: true,
                 permission_help: {
                   guidance: error.guidance,
                   requirements: error.requirements,
                   settings_link: error.settings_link,
                 }.compact,
               },
               status: :bad_gateway
      end
    end

    private

    def render_connection_error(error, provider:)
      ConnectionError.log(error, operation: action_name, provider: provider)
      category = ConnectionError.category(error)
      description =
        I18n.t(
          "#{provider}.error.connection.#{category}",
          default: :"discourse_crm.sync_activity.errors.connection",
        )
      render json: { errors: [description], error_type: category }, status: :bad_gateway
    end

    def ensure_configurations_enabled
      unless current_user&.upcoming_change_enabled?(:enable_guided_sync_configuration)
        head :not_found
      end
    end
  end
end
