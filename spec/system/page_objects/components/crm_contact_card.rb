# frozen_string_literal: true

module PageObjects
  module Components
    class CrmContactCard < PageObjects::Components::Base
      def initialize(selector)
        @selector = selector
      end

      def has_heading?(text)
        has_css?("#{@selector} .crm-contact-card__heading", exact_text: text)
      end

      def has_subheading?(text)
        has_css?("#{@selector} .crm-contact-card__subheading", exact_text: text)
      end

      def has_highlight?(text)
        has_css?("#{@selector} [data-test-card-highlight]", exact_text: text)
      end

      def has_no_highlight?
        has_no_css?("#{@selector} [data-test-card-highlight]")
      end

      def has_card_tag?(text)
        has_css?("#{@selector} .crm-contact-card__tags .d-pill", exact_text: text)
      end

      def has_detail?(label, value)
        has_css?(
          "#{@selector} dl.crm-contact-card__details > div",
          text: /\A#{Regexp.escape(label)}\s*#{Regexp.escape(value)}\z/,
        )
      end

      def has_details?(*labels)
        has_css?("#{@selector} .crm-contact-card__label", count: labels.size) &&
          labels.each_with_index.all? do |label, index|
            has_css?(
              "#{@selector} dl.crm-contact-card__details > div:nth-child(#{index + 1}) .crm-contact-card__label",
              exact_text: label,
            )
          end
      end

      def has_placeholders?
        has_css?("#{@selector} .crm-contact-card__placeholder.--heading") &&
          has_css?("#{@selector} .crm-contact-card__details .crm-contact-card__placeholder")
      end

      def has_crm_link?(text, href)
        has_css?("#{@selector} .crm-contact-card__footer a[href='#{href}']", text: text)
      end

      def has_no_details_button?
        has_no_css?("#{@selector} .crm-contact-card__footer .btn-primary")
      end
    end
  end
end
