# frozen_string_literal: true

class AddPulledAtToCrmRecords < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_records, :pulled_at, :datetime
  end
end
