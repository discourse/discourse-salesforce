# frozen_string_literal: true

require_relative "salesforce_configurations"

module PageObjects
  module Pages
    class CrmSegments < PageObjects::Pages::SalesforceConfigurations
      def visit
        page.visit("/admin/plugins/discourse-salesforce/segments")
        self
      end

      def define_segment
        find("[data-test-define-segment], [data-test-no-segments] button").click
        self
      end

      def has_pull_required_notice?
        has_css?(
          "[data-test-segments-need-pull]",
          text: I18n.t("js.salesforce.guided_sync.segments.empty_no_pull"),
        )
      end

      def open_data_sync
        find("[data-test-segments-need-pull] button").click
        self
      end

      def has_no_configuration_selector?
        has_no_css?('[data-name="configuration_id"]')
      end

      def fill_name(name)
        form.field("name").fill_in(name)
        self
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

      def enable_flair
        form.field("flair_enabled").check
        self
      end

      def has_flair_enabled?
        form.field("flair_enabled").checked?
      end

      def choose_flair_text(property_id)
        form.field("flair_text_property").select(property_id)
        self
      end

      def has_flair_text?(property_id)
        form.field("flair_text_property").has_value?(property_id)
      end

      def choose_flair_property(label)
        pick_from_multi_select("flair_properties", label)
      end

      def has_flair_property?(label)
        has_css?(
          '[data-name="flair_properties"] .d-multi-select-trigger__selected-item',
          text: label,
        )
      end

      def choose_flair_group(group)
        pick_from_multi_select("flair_group_ids", group.name)
      end

      def has_flair_group?(group)
        has_css?(
          '[data-name="flair_group_ids"] .d-multi-select-trigger__selected-item',
          text: group.name,
        )
      end

      def has_flair_preview?(text)
        has_css?("[data-test-flair-preview] .crm-flair__text", exact_text: text)
      end

      def has_condition_value?(index, value)
        form.collection_field("conditions", index, "value").has_value?(value)
      end

      def has_segment?(name, status: nil)
        row = "[data-test-segment]"
        has_css?(row, text: name) &&
          (status.nil? || has_css?("#{row} [data-test-segment-status='#{status}']"))
      end

      def has_no_segment?(name)
        has_no_css?("[data-test-segment]", text: name)
      end

      def has_connection_changed_notice?
        has_css?(
          "[data-test-connection-changed]",
          text: I18n.t("js.salesforce.guided_sync.segments.errors.connection_changed"),
        )
      end

      def open_segment(name)
        find("[data-test-segment]", text: name).find("[data-test-configure-segment]").click
        self
      end

      def delete_segment(name)
        find("[data-test-segment]", text: name).find("[data-test-delete-segment]").click
        PageObjects::Components::Dialog.new.click_danger
        self
      end

      private

      def back_label
        I18n.t("js.salesforce.guided_sync.segments.back")
      end

      def pick_from_multi_select(field, text)
        find("[data-name=\"#{field}\"] .d-multi-select-trigger__expand-btn").click
        find(".d-multi-select__search-input").fill_in(with: text)
        find(".d-multi-select__result", text: text).click
        find(".crm-segment-editor__heading").click
        self
      end

      def form
        PageObjects::Components::FormKit.new(".crm-segment-form")
      end

      def group_chooser
        PageObjects::Components::SelectKit.new('[data-name="group_id"] .group-chooser')
      end
    end
  end
end
