# frozen_string_literal: true

require_relative "../components/crm_card_template_preview"

module PageObjects
  module Pages
    class CrmCardTemplates < PageObjects::Pages::Base
      EDITOR = ".crm-card-template-editor"
      LIST = ".crm-card-templates"
      ROW = "[data-test-template]"
      TAB = ".admin-plugin-config-page__top-nav-item"

      def visit
        page.visit("/admin/plugins/discourse-salesforce/card-templates")
        self
      end

      def open_tab
        find(TAB, text: I18n.t("js.salesforce.card_templates.nav_title")).click
        self
      end

      def has_notice?(text)
        has_css?(LIST, text: text)
      end

      def add_template
        find("[data-test-new-template]").click
        self
      end

      def has_no_add_template_button?
        has_no_css?("[data-test-new-template]")
      end

      def open_configurations
        find("#{LIST} [data-test-open-configurations]").click
        self
      end

      def has_data_sources?(*configurations)
        has_select?("source_id", with_options: configurations.map(&:name))
      end

      def choose_data_source(configuration)
        form.field("source_id").select(configuration.id)
        self
      end

      def has_data_source_locked?
        form.field("source_id").disabled?
      end

      def fill_name(name)
        form.field("name").fill_in(name)
        self
      end

      def has_name?(name)
        form.field("name").has_value?(name)
      end

      def has_field_error?(name, message)
        form.field(name).has_errors?(message)
      end

      def choose_slot(slot, property_id)
        form.field(slot).select(property_id)
        self
      end

      def has_slot?(slot, property_id)
        form.field(slot).has_value?(property_id)
      end

      def has_no_slot?(slot)
        form.field(slot).has_no_value?
      end

      def clear_slot(slot)
        form.field(slot).select_none
        self
      end

      def has_missing_slot?(slot, name)
        has_css?(
          "#{EDITOR} [data-name='#{slot}'] option:checked",
          exact_text: missing_label(name),
          visible: :all,
        )
      end

      def has_missing_property_warning?(name)
        has_css?("#{EDITOR} .form-kit__alert", text: not_pulled_message(name))
      end

      def has_no_missing_property_warning?
        has_no_css?("#{EDITOR} .form-kit__alert")
      end

      def has_slot_choices?(slot, *labels)
        has_select?(slot, with_options: labels)
      end

      def has_no_slot_choice?(slot, label)
        has_no_css?("#{EDITOR} [data-name='#{slot}'] option", exact_text: label, visible: :all)
      end

      def add_tag(label)
        form.field("tags").select(label)
        self
      end

      def remove_tag(property_id)
        tags.remove(property_id)
        self
      end

      def has_tags?(*property_ids)
        tags.has_chips?(*property_ids)
      end

      def has_missing_tag?(name)
        tags.has_chip_name?(missing_label(name))
      end

      def has_tag_limit?
        tags.open
        limited = tags.message(:limit).present?
        tags.close
        limited
      end

      def add_detail(property_id = nil)
        index = all(detail_rows, minimum: 0).size
        find("[data-test-add-detail]").click
        form.field("details.#{index}.property").select(property_id) if property_id
        self
      end

      def has_add_detail_disabled?
        has_css?("[data-test-add-detail][disabled]")
      end

      def move_detail(index, target)
        PageObjects::Components::ReorderableList.new(detail_row(index)).move(target)
        self
      end

      def remove_detail(index)
        find("#{detail_row(index)} .d-reorderable-list__remove").click
        self
      end

      def has_detail?(index, property_id)
        form.field("details.#{index}.property").has_value?(property_id)
      end

      def has_no_detail_property?(index)
        form.field("details.#{index}.property").has_no_value?
      end

      def has_detail_count?(count)
        has_css?(detail_rows, count: count)
      end

      def choose_group(group)
        form.field("group_ids").select(group.id)
        self
      end

      def has_groups?(*groups)
        form.field("group_ids").has_value?(groups.map(&:id).join(","))
      end

      def save
        form.submit
        self
      end

      def cancel
        find("#{EDITOR} .form-kit__actions .btn-link").click
        self
      end

      def has_unsaved_changes_prompt?
        dialog.has_content?(I18n.t("js.form_kit.dirty_form"))
      end

      def confirm_leaving
        dialog.click_yes
        self
      end

      def has_template_warning?(name, property)
        find(ROW, text: name).has_css?(
          "[data-test-template-warning]",
          exact_text: not_pulled_message(property),
        )
      end

      def has_template?(name, source: nil, groups: nil)
        row = find(ROW, text: name)
        (source.nil? || row.has_css?("td:nth-child(2) span", exact_text: source.name)) &&
          (
            groups.nil? ||
              (
                row.has_css?("#{LIST}__groups .d-pill", count: groups.size) &&
                  groups.all? { |group| row.has_css?("#{LIST}__groups .d-pill", exact_text: group) }
              )
          )
      end

      def has_no_template?(name)
        has_no_css?(ROW, text: name)
      end

      def open_template(name)
        find(ROW, text: name).find("[data-test-edit-template]").click
        self
      end

      def delete_template(name)
        find(ROW, text: name).find("[data-test-delete-template]").click
        self
      end

      def has_delete_prompt?(text)
        dialog.has_content?(text)
      end

      def confirm_delete
        dialog.click_danger
        self
      end

      def preview
        PageObjects::Components::CrmCardTemplatePreview.new
      end

      private

      def detail_rows
        "#{EDITOR}__details .d-reorderable-list__row"
      end

      def detail_row(index)
        "#{detail_rows}:nth-child(#{index + 1})"
      end

      def missing_label(name)
        I18n.t("js.salesforce.card_templates.missing_property", property: name)
      end

      def not_pulled_message(name)
        I18n.t("js.salesforce.card_templates.property_not_pulled", property: name)
      end

      def tags
        PageObjects::Components::UiKit::DSelect.at("#{EDITOR} [data-name='tags'] .d-select")
      end

      def form
        PageObjects::Components::FormKit.new("#{EDITOR} .form-kit")
      end

      def dialog
        PageObjects::Components::Dialog.new
      end
    end
  end
end
