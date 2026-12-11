# frozen_string_literal: true

class AddCreateCaseContactToCrmSyncConfigurations < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_sync_configurations, :create_case_contact, :boolean, null: false, default: false
  end
end
