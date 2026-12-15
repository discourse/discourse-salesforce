# frozen_string_literal: true

class IndexCrmSyncAttemptsByConfigurationAndPost < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX_NAME = "idx_crm_sync_attempts_configuration_post_id"

  def up
    remove_index :crm_sync_attempts, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
    add_index :crm_sync_attempts,
              %i[configuration_id post_id id],
              name: INDEX_NAME,
              where: "post_id IS NOT NULL",
              algorithm: :concurrently
  end

  def down
    remove_index :crm_sync_attempts, name: INDEX_NAME, algorithm: :concurrently
  end
end
