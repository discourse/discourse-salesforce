# frozen_string_literal: true

require_relative "crm_contact_card"

module PageObjects
  module Components
    class CrmCardTemplatePreview < PageObjects::Components::Base
      SELECTOR = ".crm-card-template-preview"

      def has_badge?(text)
        has_css?("#{SELECTOR} [data-test-preview-badge]", exact_text: text)
      end

      def has_no_badge?
        has_no_css?("#{SELECTOR} [data-test-preview-badge]")
      end

      def has_sample?(user)
        has_css?("#{SELECTOR} .crm-card-template-preview__username", exact_text: user.username)
      end

      def has_example_contact?
        has_css?(
          "#{SELECTOR} .crm-card-template-preview__username",
          exact_text: I18n.t("discourse_crm.card.example_contact"),
        ) && has_css?(SELECTOR, text: I18n.t("js.salesforce.card_templates.preview_example")) &&
          has_no_css?("#{SELECTOR} .d-select")
      end

      def choose_sample(user)
        PageObjects::Components::UiKit::DSelect.at("#{SELECTOR} .d-select").select(user.id)
        self
      end

      def card
        PageObjects::Components::CrmContactCard.new("#{SELECTOR} .crm-contact-info.--card")
      end

      def open_full_details
        find("#{SELECTOR} [data-d-tab='details']").click
        self
      end

      def details
        PageObjects::Components::CrmContactCard.new("#{SELECTOR} .crm-contact-info.--details")
      end
    end
  end
end
