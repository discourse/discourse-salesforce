# frozen_string_literal: true

module DiscourseCrm
  class CardTemplateSerializer < ApplicationSerializer
    attributes :id,
               :name,
               :configuration_id,
               :configuration_name,
               :badge_property,
               :heading_property,
               :subheading_property,
               :highlight_property,
               :tag_properties,
               :details,
               :sections,
               :group_ids,
               :segment_count,
               :updated_at,
               :connection_changed,
               :missing_properties

    def configuration_name
      object.configuration.name
    end

    def segment_count
      counts = @options[:segment_counts]
      counts ? counts.fetch(object.id, 0) : object.segments.count
    end

    def connection_changed
      object.connection_changed?
    end

    def missing_properties
      object.missing_properties(object.configuration.pulled_properties)
    end
  end
end
