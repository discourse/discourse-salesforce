# frozen_string_literal: true

module DiscourseCrm
  class CardTemplate::Destroy
    include Service::Base

    params do
      attribute :card_template_id, :integer

      validates :card_template_id, presence: true
    end

    policy :can_manage
    model :card_template
    step :destroy_card_template

    private

    def can_manage(guardian:)
      guardian.can_manage_crm_card_templates?
    end

    def fetch_card_template(params:)
      DiscourseCrm::CardTemplate.find_by(id: params.card_template_id)
    end

    def destroy_card_template(card_template:)
      card_template.destroy!
    end
  end
end
