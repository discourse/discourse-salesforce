# frozen_string_literal: true

class AddCategoryIdsToCrmSyncConfigurations < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_sync_configurations,
               :category_ids,
               :integer,
               array: true,
               default: [],
               null: false
  end
end
