# frozen_string_literal: true

module PageObjects
  module Pages
    class SalesforceConfigurations < PageObjects::Pages::Base
      NEW_MENU = ".salesforce-sync-configurations__new"

      def visit
        page.visit("/admin/plugins/discourse-salesforce/data-sync")
        self
      end

      def visit_users_push_page_for(configuration)
        page.visit(
          "/admin/plugins/discourse-salesforce/data-sync/users-push/#{configuration.id}/edit",
        )
        self
      end

      def start_sending_users
        start_new("users", "[data-test-sync-users]")
      end

      def return_through_history(steps)
        page.execute_script("history.go(-#{steps})")
        self
      end

      def has_configuration_name?(name)
        has_css?(".d-page-subheader__title", text: name)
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

      def cancel
        find(".d-floating-control-bar .btn-default").click
        self
      end

      def go_back
        find(".back-button", text: back_label).click
        self
      end

      def has_standalone_page?
        has_css?(".back-button", text: back_label) &&
          has_no_css?(".admin-plugin-config-page__top-nav-item")
      end

      def has_save_bar?(cancel:, save:)
        has_css?(".d-floating-control-bar .btn-default", text: cancel) &&
          has_css?("#crm-editor-save", text: save)
      end

      def has_no_save_bar?
        has_no_css?(".d-floating-control-bar")
      end

      def has_list?
        has_css?(".salesforce-sync-configurations")
      end

      def has_configuration?(name)
        has_css?("[data-test-configuration]", text: name)
      end

      def has_connection_changed_flag?(configuration)
        has_css?(
          "[data-test-configuration='#{configuration.id}'] [data-test-sync-status]",
          text: I18n.t("js.salesforce.guided_sync.connection_changed_short"),
        )
      end

      def has_connection_changed_notice?
        has_css?(
          "[data-test-connection-changed]",
          text: I18n.t("js.salesforce.guided_sync.connection_changed"),
        )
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

      def has_no_configuration?(name)
        has_no_css?("[data-test-configuration]", text: name)
      end

      def delete_configuration(name)
        find("[data-test-configuration]", text: name).find("[data-test-delete-configuration]").click
        self
      end

      def open_configuration(name)
        find("[data-test-configuration]", text: name).find("[data-test-configure]").click
        self
      end

      private

      def back_label
        I18n.t("js.salesforce.guided_sync.back")
      end
    end
  end
end
