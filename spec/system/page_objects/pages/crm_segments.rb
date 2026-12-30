# frozen_string_literal: true

require_relative "salesforce_configurations"
require_relative "../components/crm_card_template_preview"

module PageObjects
  module Pages
    class CrmSegments < PageObjects::Pages::SalesforceConfigurations
      def define_segment
        start_new("segment", "[data-test-define-segment]")
      end

      def has_no_configuration_selector?
        has_no_css?('[data-name="configuration_id"]')
      end

      def choose_property(index, property_id)
        form.collection_field("conditions", index, "property").select(property_id)
        self
      end

      def choose_operator(index, operator)
        form.collection_field("conditions", index, "operator").select(operator)
        self
      end

      def fill_value(index, value)
        form.collection_field("conditions", index, "value").fill_in(value)
        self
      end

      def submit_with_enter
        find('input[name="conditions.0.value"]').send_keys(:enter)
        self
      end

      def add_condition
        find("[data-test-add-condition]").click
        self
      end

      def choose_match(value)
        form.field("match").select(value)
        self
      end

      def has_match?(value)
        form.field("match").has_value?(value)
      end

      def choose_group(group)
        group_chooser.expand
        group_chooser.select_row_by_value(group.id)
        self
      end

      def has_group?(group)
        group_chooser.has_selected_names?(group.name)
      end

      def clear_group
        group_chooser.expand
        group_chooser.clear
        group_chooser.collapse
        self
      end

      def has_no_removal_option?
        has_no_css?('[data-name="remove_unmatched"]')
      end

      def enable_removal
        form.field("remove_unmatched").check
        self
      end

      def has_removal_disabled?
        form.field("remove_unmatched").unchecked?
      end

      def has_removal_enabled?
        form.field("remove_unmatched").checked?
      end

      def has_preview?(text)
        has_css?("[data-test-preview]", text: text)
      end

      def enable_card
        form.field("show_card").check
        self
      end

      def has_card_enabled?
        form.field("show_card").checked?
      end

      def choose_card_template(template)
        form.field("card_template_id").select(template.id)
        self
      end

      def has_card_template?(template)
        form.field("card_template_id").has_value?(template.id.to_s)
      end

      def has_card_template_choices?(*templates)
        has_select?(
          "card_template_id",
          options: [
            I18n.t("js.salesforce.guided_sync.segments.choose_card_template"),
            *templates.map(&:name),
          ],
        )
      end

      def has_manage_templates_link?
        has_css?(
          "[data-test-manage-templates-link][href='/admin/plugins/discourse-salesforce/card-templates']",
        )
      end

      def has_error?(text)
        has_css?(".crm-segment-form .form-kit__errors-summary-list", text: text)
      end

      def card_preview
        PageObjects::Components::CrmCardTemplatePreview.new
      end

      def has_condition_value?(index, value)
        form.collection_field("conditions", index, "value").has_value?(value)
      end

      def has_segment?(name, configuration: nil, group: nil, status: nil)
        row = "[data-test-segment]"
        has_css?(row, text: name) &&
          (
            configuration.nil? ||
              has_css?("#{row} [data-test-segment-configuration]", text: configuration.name)
          ) && (group.nil? || has_css?(row, text: group.name)) &&
          (status.nil? || has_css?("#{row} [data-test-segment-status='#{status}']"))
      end

      def has_no_segment?(name)
        has_no_css?("[data-test-segment]", text: name)
      end

      def has_member_count?(name, count)
        find("[data-test-segment]", text: name).has_css?(
          "[data-test-segment-members]",
          exact_text: I18n.t("js.salesforce.guided_sync.segments.member_count", count: count),
        )
      end

      def open_segment(name)
        find("[data-test-segment]", text: name).find("[data-test-configure-segment]").click
        self
      end

      def delete_segment(name)
        find("[data-test-segment]", text: name).find("[data-test-delete-segment]").click
        self
      end

      def has_delete_prompt?(text)
        PageObjects::Components::Dialog.new.has_content?(text)
      end

      def confirm_delete
        PageObjects::Components::Dialog.new.click_danger
        self
      end

      private

      def form
        PageObjects::Components::FormKit.new(".crm-segment-form")
      end

      def group_chooser
        PageObjects::Components::SelectKit.new('[data-name="group_id"] .group-chooser')
      end
    end
  end
end
