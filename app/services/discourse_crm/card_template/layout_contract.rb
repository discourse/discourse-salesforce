# frozen_string_literal: true

module DiscourseCrm
  class CardTemplate::LayoutContract < Service::ContractBase
    attribute :badge_property, :string
    attribute :heading_property, :string
    attribute :subheading_property, :string
    attribute :highlight_property, :string
    attribute :tag_properties, :array, default: []
    attribute :details, :array, default: [] do
      attribute :property, :string
      attribute :label, :string, default: ""

      validates :property, presence: true
    end

    validate :tag_properties_are_property_ids
    validate :details_are_rows

    def tag_properties_are_property_ids
      return if tag_properties.is_a?(Array) && tag_properties.all?(String)
      errors.add(:tag_properties, :invalid)
    end

    def details_are_rows
      errors.add(:details, :invalid) unless details.is_a?(Array)
    end

    def layout
      {
        badge_property: badge_property.presence,
        heading_property: heading_property.presence,
        subheading_property: subheading_property.presence,
        highlight_property: highlight_property.presence,
        tag_properties:,
        details:
          details.map { |detail| { property: detail.property, label: detail.label.to_s.strip } },
      }
    end
  end
end
