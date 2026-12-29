# frozen_string_literal: true

require_relative "crm_contact_card"

module PageObjects
  module Components
    class CrmContactPanel < PageObjects::Components::Base
      SELECTOR = ".d-floating-side-panel"

      def has_synced?(text)
        has_css?("#{SELECTOR}__byline", exact_text: text)
      end

      def has_crm_link?(text, href)
        has_css?("#{SELECTOR} a[href='#{href}']", text: text)
      end

      def details
        PageObjects::Components::CrmContactCard.new("#{SELECTOR} .crm-contact-info.--details")
      end

      def close
        find("#{SELECTOR}__close").click
        self
      end

      def closed?
        has_no_css?(SELECTOR)
      end
    end
  end
end
