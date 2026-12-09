# frozen_string_literal: true

module PageObjects
  module Pages
    class SalesforceConfigurations < PageObjects::Pages::Base
      NEW_MENU = ".salesforce-sync-configurations__new"

      def visit
        page.visit("/admin/plugins/discourse-salesforce/configurations")
        self
      end

      def start_pull
        start_new("pull", "[data-test-pull-crm]")
      end

      def open_new_menu
        find(NEW_MENU).click
        self
      end

      def has_pull_disabled?
        has_css?('[data-test-new-option="pull"][disabled]')
      end

      def has_pull_object?(label)
        has_css?('[data-name="target"] .form-kit__control-menu-trigger', text: label)
      end

      def choose_pull_target(value)
        PageObjects::Components::FormKitField.new('[data-name="target"]').select(value)
        self
      end

      def add_property(name)
        find("[data-test-add-pull-field]").click
        index = all(".salesforce-sync-configuration__mapping-row").size - 1
        choose_menu_item("[data-name=\"pull_mappings.#{index}.source\"]", name)
        self
      end

      def choose_destination(property, value)
        choose_menu_item("[data-test-mapping=\"#{property}\"] [data-name$=\".destination\"]", value)
        self
      end

      def choose_policy(property, value)
        PageObjects::Components::FormKitField.new(
          "[data-test-mapping=\"#{property}\"] [data-name$=\".policy\"]",
        ).select(value)
        self
      end

      def has_property?(property, destination: nil)
        row = "[data-test-mapping=\"#{property}\"]"
        destination ? has_css?(row, text: destination) : has_css?(row)
      end

      def has_mapping_error?(index, text)
        has_css?("[data-name=\"pull_mappings.#{index}.destination\"] .form-kit__errors", text: text)
      end

      def choose_schedule(value)
        PageObjects::Components::FormKitField.new('[data-name="schedule"]').select(value)
        self
      end

      def has_schedule?(value)
        has_css?("[data-name=\"schedule\"] option[value=\"#{value}\"]:checked")
      end

      def save
        find("#crm-editor-save").click
        self
      end

      def has_configuration?(name, type:, scope:)
        has_css?("[data-test-configuration]", text: name) &&
          has_css?("[data-test-configuration]", text: type) &&
          has_css?("[data-test-configuration] [data-test-configuration-scope]", text: scope)
      end

      def choose_menu_item(field, value)
        find("#{field} .form-kit__control-menu-trigger").click
        find(".form-kit__control-menu-item[data-value=\"#{value}\"] button").click
      end

      def start_new(option, landing_card)
        entry = find("#{NEW_MENU}, #{landing_card}")
        if entry.matches_css?(NEW_MENU, wait: 0)
          entry.click
          find("[data-test-new-option=\"#{option}\"]").click
        else
          entry.click
        end
        self
      end

      def open_configuration(name)
        find("[data-test-configuration]", text: name).find("[data-test-configure]").click
        self
      end
    end
  end
end
