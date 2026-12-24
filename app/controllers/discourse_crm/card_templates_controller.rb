# frozen_string_literal: true

module DiscourseCrm
  class CardTemplatesController < ::Admin::AdminController
    requires_plugin ::Salesforce::PLUGIN_NAME

    include GuidedSyncEndpoint

    before_action :ensure_segments_enabled

    def index
      render json: {
               card_templates:
                 serialize_data(
                   CardTemplate.includes(:configuration).order(:id),
                   CardTemplateSerializer,
                   segment_counts: CardTemplate.segment_counts,
                 ),
               groups: CardTemplate.available_groups,
               **SyncConfiguration.user_pull_choices,
             }
    end

    def create
      CardTemplate::Create.call(service_params) do |result|
        on_success do |card_template:|
          render json: serialize_card_template(card_template), status: :created
        end
        on_failed_contract do |contract|
          render_json_error(contract.errors.full_messages, status: :bad_request)
        end
        on_failed_policy(:can_manage) { raise Discourse::InvalidAccess }
        on_model_not_found(:configuration) { render_no_pull }
        on_model_errors(:card_template) { |card_template| render_json_error(card_template) }
      end
    end

    def update
      CardTemplate::Update.call(card_template_params) do |result|
        on_success { |card_template:| render json: serialize_card_template(card_template) }
        on_failed_contract do |contract|
          render_json_error(contract.errors.full_messages, status: :bad_request)
        end
        on_failed_policy(:can_manage) { raise Discourse::InvalidAccess }
        on_model_not_found(:card_template) { raise Discourse::NotFound }
        on_model_errors(:card_template) { |card_template| render_json_error(card_template) }
      end
    end

    def destroy
      CardTemplate::Destroy.call(card_template_params) do |result|
        on_success { head :no_content }
        on_failed_contract do |contract|
          render_json_error(contract.errors.full_messages, status: :bad_request)
        end
        on_failed_policy(:can_manage) { raise Discourse::InvalidAccess }
        on_model_not_found(:card_template) { raise Discourse::NotFound }
      end
    end

    def samples
      CardTemplate::ListSamples.call(service_params) do |result|
        on_success do |samples:|
          render json: { samples: serialize_data(samples, CardSampleSerializer) }
        end
        on_failed_contract do |contract|
          render_json_error(contract.errors.full_messages, status: :bad_request)
        end
        on_failed_policy(:can_manage) { raise Discourse::InvalidAccess }
        on_model_not_found(:configuration) { render_no_pull }
      end
    end

    private

    def ensure_segments_enabled
      raise Discourse::NotFound unless SiteSetting.crm_segments_enabled
    end

    def card_template_params
      service_params.deep_merge(params: { card_template_id: params[:id] })
    end

    def serialize_card_template(card_template)
      serialize_data(card_template, CardTemplateSerializer, root: false)
    end

    def render_no_pull
      render_json_error(
        I18n.t("salesforce.card_templates.errors.no_pull_configured"),
        status: :unprocessable_entity,
      )
    end
  end
end
