# frozen_string_literal: true

require_relative "../components/crm_card_template_preview"

module PageObjects
  module Pages
    class CrmCardTemplates < PageObjects::Pages::Base
      EDITOR = ".crm-card-template-editor"
      ADD_SECTION = "#{EDITOR} .form-kit__section .form-kit__actions .form-kit__button"
      LIST = ".crm-card-templates"
      ROW = "[data-test-template]"
      SECTION = ".crm-card-template-section"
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
        limited?(tags)
      end

      def add_detail(label)
        form.field("details").select(label)
        self
      end

      def remove_detail(property_id)
        details.remove(property_id)
        self
      end

      def has_details?(*property_ids)
        details.has_chips?(*property_ids)
      end

      def has_missing_detail?(name)
        details.has_chip_name?(missing_label(name))
      end

      def has_detail_limit?
        limited?(details)
      end

      def add_section(title, *property_ids)
        index = all(SECTION, minimum: 0).size
        find(ADD_SECTION).click
        form.field("sections.#{index}.title").fill_in(title)
        property_ids.each_with_index do |property_id, position|
          add_section_field(index) if position > 0
          choose_section_field(index, position, property_id)
        end
        self
      end

      def choose_section_field(index, position, property_id)
        form.field("sections.#{index}.fields.#{position}.property").select(property_id)
        self
      end

      def add_blank_sections(count)
        count.times { find(ADD_SECTION).click }
        self
      end

      def has_no_add_section_button?
        has_no_css?(ADD_SECTION)
      end

      def fill_section_title(index, title)
        form.field("sections.#{index}.title").fill_in(title)
        self
      end

      def has_section_title_error?(index, message)
        form.field("sections.#{index}.title").has_errors?(message)
      end

      def add_section_fields(index, *property_ids)
        offset = section(index).all(".d-reorderable-list__row").size
        property_ids.each_with_index do |property_id, position|
          add_section_field(index)
          choose_section_field(index, offset + position, property_id)
        end
        self
      end

      def has_no_section_field_choice?(index, position, label)
        has_no_css?(
          "#{EDITOR} [data-name='sections.#{index}.fields.#{position}.property'] option",
          exact_text: label,
          visible: :all,
        )
      end

      def has_no_add_field_button?(index)
        section(index).has_no_css?(".form-kit__button")
      end

      def remove_section(index)
        section(index).find("#{SECTION}__actions .btn:last-child").click
        self
      end

      def move_section_down(index)
        section(index).find("#{SECTION}__actions .btn:nth-child(2)").click
        self
      end

      def remove_section_field(index, position)
        section(index).find(
          ".d-reorderable-list__row:nth-child(#{position + 1}) .d-reorderable-list__remove",
        ).click
        self
      end

      def has_section?(index, title, *property_ids)
        form.field("sections.#{index}.title").has_value?(title) &&
          section(index).has_css?(".d-reorderable-list__row", count: property_ids.size) &&
          property_ids.each_with_index.all? do |property_id, position|
            form.field("sections.#{index}.fields.#{position}.property").has_value?(property_id)
          end
      end

      def has_sections?(count)
        has_css?(SECTION, count:)
      end

      def has_missing_section_field?(index, position, name)
        has_css?(
          "#{EDITOR} [data-name='sections.#{index}.fields.#{position}.property'] option:checked",
          exact_text: missing_label(name),
          visible: :all,
        )
      end

      def has_section_field_error?(index, position, message)
        form.field("sections.#{index}.fields.#{position}.property").has_errors?(message)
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

      def missing_label(name)
        I18n.t("js.salesforce.card_templates.missing_property", property: name)
      end

      def not_pulled_message(name)
        I18n.t("js.salesforce.card_templates.property_not_pulled", property: name)
      end

      def section(index)
        find("#{SECTION}:nth-child(#{index + 1})")
      end

      def add_section_field(index)
        section(index).find(".form-kit__button").click
      end

      def tags
        PageObjects::Components::UiKit::DSelect.at("#{EDITOR} [data-name='tags'] .d-select")
      end

      def details
        PageObjects::Components::UiKit::DSelect.at("#{EDITOR} [data-name='details'] .d-select")
      end

      def limited?(select)
        select.open
        limited = select.message(:limit).present?
        select.close
        limited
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
