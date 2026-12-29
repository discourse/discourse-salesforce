# frozen_string_literal: true

require_relative "crm_contact_card"
require_relative "crm_contact_panel"

module PageObjects
  module Components
    class CrmBadge < PageObjects::Components::Base
      CARD = ".fk-d-tooltip__content[data-identifier='crm-card'] .crm-contact-info.--card"

      def initialize(post)
        @post = post
      end

      def has_text?(text)
        has_css?("#{selector} .d-pill", exact_text: text)
      end

      def has_no_badge?
        has_no_css?(selector)
      end

      def hover
        find("#{selector} .d-pill").hover
        self
      end

      def press(key)
        find(selector).send_keys(key)
        self
      end

      def close_card
        find("#{CARD} a").send_keys(:escape)
        self
      end

      def has_focus?
        has_css?("#{selector}:focus")
      end

      def has_no_card?
        has_no_css?(CARD)
      end

      def card
        PageObjects::Components::CrmContactCard.new(CARD)
      end

      def panel
        PageObjects::Components::CrmContactPanel.new
      end

      private

      def selector
        "#post_#{@post.post_number} [data-test-crm-badge]"
      end
    end
  end
end
