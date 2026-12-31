# frozen_string_literal: true
class MoveCrmSegmentFlairToCardTemplates < ActiveRecord::Migration[8.1]
  FLAIR_COLUMNS = %i[flair_enabled flair_text_property flair_properties flair_group_ids]
  REQUIRED_FLAIR_COLUMNS = %i[flair_enabled flair_properties flair_group_ids]
  MAX_DETAILS = 4
  MAX_TAGS = 5

  def up
    execute <<~SQL
      WITH flaired AS (
        SELECT
          id,
          configuration_id,
          name,
          flair_text_property,
          flair_properties,
          flair_group_ids,
          nextval('crm_card_templates_id_seq') AS template_id
        FROM crm_segments
        WHERE flair_enabled AND card_template_id IS NULL
      ),
      created AS (
        INSERT INTO crm_card_templates (
          id,
          configuration_id,
          name,
          badge_property,
          details,
          tag_properties,
          group_ids,
          created_at,
          updated_at
        )
        SELECT
          flaired.template_id,
          flaired.configuration_id,
          flaired.name,
          flaired.flair_text_property,
          COALESCE(
            (
              SELECT jsonb_agg(
                jsonb_build_object('property', property, 'label', '') ORDER BY position
              )
              FROM jsonb_array_elements_text(flaired.flair_properties)
                WITH ORDINALITY AS listed(property, position)
              WHERE position <= #{MAX_DETAILS}
            ),
            '[]'::jsonb
          ),
          COALESCE(
            (
              SELECT jsonb_agg(property ORDER BY position)
              FROM jsonb_array_elements_text(flaired.flair_properties)
                WITH ORDINALITY AS listed(property, position)
              WHERE position > #{MAX_DETAILS} AND position <= #{MAX_DETAILS + MAX_TAGS}
            ),
            '[]'::jsonb
          ),
          flaired.flair_group_ids,
          NOW(),
          NOW()
        FROM flaired
      )
      UPDATE crm_segments
      SET card_template_id = flaired.template_id
      FROM flaired
      WHERE crm_segments.id = flaired.id
    SQL

    REQUIRED_FLAIR_COLUMNS.each do |column|
      change_column_null :crm_segments, column, true
      change_column_default :crm_segments, column, nil
    end
    FLAIR_COLUMNS.each { |column| Migration::ColumnDropper.mark_readonly(:crm_segments, column) }
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
