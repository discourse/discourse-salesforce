# frozen_string_literal: true
class AddSectionsToCrmCardTemplates < ActiveRecord::Migration[8.1]
  def change
    add_column :crm_card_templates, :sections, :jsonb, null: false, default: []
  end
end
