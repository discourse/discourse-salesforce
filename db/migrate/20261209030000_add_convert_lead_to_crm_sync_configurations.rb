# frozen_string_literal: true

class AddConvertLeadToCrmSyncConfigurations < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_sync_configurations, :convert_lead, :boolean, null: false, default: false
  end
end
