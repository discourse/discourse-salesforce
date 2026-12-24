# frozen_string_literal: true

module DiscourseCrm
  class CardTemplate::Create
    include Service::Base

    params base_class: DiscourseCrm::CardTemplate::DefinitionContract do
      attribute :configuration_id, :integer

      validates :configuration_id, presence: true
    end

    policy :can_manage
    model :configuration
    model :card_template, :create_card_template

    private

    def can_manage(guardian:)
      guardian.can_manage_crm_card_templates?
    end

    def fetch_configuration(params:)
      DiscourseCrm::SyncConfiguration.active.user_pulls.find_by(id: params.configuration_id)
    end

    def create_card_template(params:, configuration:)
      DiscourseCrm::CardTemplate.create(configuration:, **params.definition)
    end
  end
end
