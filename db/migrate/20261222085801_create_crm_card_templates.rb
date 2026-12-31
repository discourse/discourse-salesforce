# frozen_string_literal: true
class CreateCrmCardTemplates < ActiveRecord::Migration[8.1]
  def change
    create_table :crm_card_templates do |t|
      t.bigint :configuration_id, null: false
      t.string :name, null: false
      t.string :badge_property
      t.string :heading_property
      t.string :subheading_property
      t.string :highlight_property
      t.jsonb :tag_properties, null: false, default: []
      t.jsonb :details, null: false, default: []
      t.integer :group_ids, array: true, null: false, default: []
      t.timestamps
    end
    add_index :crm_card_templates, :configuration_id

    add_column :crm_segments, :card_template_id, :bigint
    add_index :crm_segments, :card_template_id
  end
end
