# frozen_string_literal: true

module DiscourseCrm
  class CardSampleSerializer < ApplicationSerializer
    attributes :id, :username, :name, :avatar_template, :example, :values, :detail_values

    delegate :user, :values, :detail_values, to: :object

    def id
      user ? user.id : CardSample::EXAMPLE_ID
    end

    def username
      user ? user.username : example_name
    end

    def name
      user ? user.name.presence || user.username : example_name
    end

    def avatar_template
      user ? user.avatar_template : User.default_template(example_name)
    end

    def example
      user.nil?
    end

    private

    def example_name
      I18n.t("discourse_crm.card.example_contact")
    end
  end
end
