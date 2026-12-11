# frozen_string_literal: true

class AddOptionsToCrmSyncConfigurations < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_sync_configurations, :options, :jsonb, default: {}, null: false
  end
end
