# frozen_string_literal: true
class DropFlairFromCrmSegments < ActiveRecord::Migration[8.1]
  DROPPED_COLUMNS = {
    crm_segments: %i[flair_enabled flair_text_property flair_properties flair_group_ids],
  }

  def up
    DROPPED_COLUMNS.each { |table, columns| Migration::ColumnDropper.execute_drop(table, columns) }
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
