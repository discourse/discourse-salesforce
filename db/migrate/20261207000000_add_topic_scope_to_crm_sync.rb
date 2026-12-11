# frozen_string_literal: true

class AddTopicScopeToCrmSync < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_sync_configurations, :tag_names, :string, array: true, default: [], null: false
    add_column :crm_sync_attempts, :post_id, :bigint
  end
end
