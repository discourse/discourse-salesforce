# frozen_string_literal: true

class AddCreateContactToCrmSyncConfigurations < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_sync_configurations, :create_contact, :boolean, null: false, default: false
  end
end
