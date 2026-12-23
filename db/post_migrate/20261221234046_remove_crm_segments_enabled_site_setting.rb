# frozen_string_literal: true
class RemoveCrmSegmentsEnabledSiteSetting < ActiveRecord::Migration[8.1]
  def up
    execute "DELETE FROM site_settings WHERE name = 'crm_segments_enabled'"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
