# frozen_string_literal: true

module PageObjects
  module Components
    class CrmContactCard < PageObjects::Components::Base
      def initialize(selector)
        @selector = selector
      end

      def has_heading?(text)
        has_css?("#{@selector} .crm-contact-info__heading", exact_text: text)
      end

      def has_subheading?(text)
        has_css?("#{@selector} .crm-contact-info__subheading", exact_text: text)
      end

      def has_highlight?(text)
        has_css?("#{@selector} [data-test-card-highlight]", exact_text: text)
      end

      def has_no_highlight?
        has_no_css?("#{@selector} [data-test-card-highlight]")
      end

      def has_card_tag?(text)
        has_css?("#{@selector} .crm-contact-info__tags .d-pill", exact_text: text)
      end

      def has_detail?(label, value)
        has_css?(
          "#{@selector} dl.crm-contact-info__fields > div",
          text: /\A#{Regexp.escape(label)}\s*#{Regexp.escape(value)}\z/,
        )
      end

      def has_details?(*labels)
        has_css?("#{@selector} .crm-contact-info__label", count: labels.size) &&
          labels.each_with_index.all? do |label, index|
            has_css?(
              "#{@selector} dl.crm-contact-info__fields > div:nth-child(#{index + 1}) .crm-contact-info__label",
              exact_text: label,
            )
          end
      end

      def has_section?(title, fields)
        rows = fields.map { |label, value| "#{Regexp.escape(label)}\\s*#{Regexp.escape(value)}" }
        has_css?(
          "#{@selector} .crm-contact-info__section",
          text: /\A#{Regexp.escape(title)}\s*#{rows.join("\\s*")}\z/,
        )
      end

      def has_sections?(count)
        has_css?("#{@selector} .crm-contact-info__section", count:)
      end

      def has_no_sections?
        has_no_css?("#{@selector} .crm-contact-info__section")
      end

      def has_placeholders?
        has_css?("#{@selector} .crm-contact-info__placeholder.--heading") &&
          has_css?("#{@selector} .crm-contact-info__fields .crm-contact-info__placeholder")
      end

      def has_crm_link?(text, href)
        has_css?("#{@selector} .crm-contact-info__footer a[href='#{href}']", text: text)
      end

      def has_details_button?
        has_css?("#{@selector} .crm-contact-info__footer .btn-primary")
      end

      def has_no_details_button?
        has_no_css?("#{@selector} .crm-contact-info__footer .btn-primary")
      end

      def view_details
        find("#{@selector} .crm-contact-info__footer .btn-primary").click
        self
      end
    end
  end
end
