# frozen_string_literal: true

module DiscourseCrm
  class CardsController < ::ApplicationController
    requires_login
    requires_plugin ::Salesforce::PLUGIN_NAME

    def show
      Card::ShowDetails.call(service_params) do |result|
        on_success { |details:| render json: details }
        on_failed_contract do |contract|
          render_json_error(contract.errors.full_messages, status: :bad_request)
        end
        on_model_not_found(:post) { raise Discourse::NotFound }
        on_failed_policy(:can_see_post) { raise Discourse::NotFound }
        on_model_not_found(:details) { raise Discourse::NotFound }
      end
    end
  end
end
