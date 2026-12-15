# frozen_string_literal: true

class AddPostIdToCrmSyncAttempts < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_sync_attempts, :post_id, :bigint
  end
end
