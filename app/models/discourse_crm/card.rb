# frozen_string_literal: true

module DiscourseCrm
  class Card
    def self.visible_segments(guardian)
      return [] unless SyncConfiguration.enabled?
      Segment
        .with_card
        .joins(:configuration)
        .merge(SyncConfiguration.active.inbound)
        .includes(:configuration, card_template: :configuration)
        .order(:id)
        .select { |segment| segment.card_template.visible_to?(guardian.user) }
    end

    def self.for_users(user_ids, guardian:)
      cards = Hash.new { |built, configuration| built[configuration] = new(configuration) }
      matches(user_ids, guardian:).transform_values do |(segment, record)|
        template = segment.card_template
        card = cards[template.configuration].build(template, record)
        card.merge(badge: card[:badge] || segment.name)
      end
    end

    def self.details_for(user_id, guardian:)
      segment, record = matches([user_id], guardian:)[user_id]
      return if segment.nil?
      template = segment.card_template
      {
        sections: new(template.configuration).sections(template, record),
        synced_at: record.pulled_at,
      }
    end

    def self.matches(user_ids, guardian:)
      return {} if user_ids.empty?
      segments = guardian.crm_card_segments
      return {} if segments.empty?

      segment_by_user = {}
      SegmentMember
        .where(segment_id: segments.map(&:id), user_id: user_ids)
        .order(:segment_id)
        .pluck(:user_id, :segment_id)
        .each do |user_id, segment_id|
          segment_by_user[user_id] ||= segments.find { |segment| segment.id == segment_id }
        end
      return {} if segment_by_user.empty?

      records_by_user = {}
      segment_by_user
        .group_by { |_, segment| segment.configuration }
        .each do |configuration, pairs|
          RecordLink
            .where(
              provider: configuration.provider,
              account: configuration.account,
              direction: "inbound",
              user_id: pairs.map(&:first),
            )
            .includes(record: :company)
            .order(:id)
            .group_by(&:user_id)
            .each { |user_id, links| records_by_user[user_id] = links.filter_map(&:record) }
        end

      segment_by_user
        .filter_map do |user_id, segment|
          records = records_by_user.fetch(user_id, [])
          record = records.find { |candidate| segment.matches?([candidate]) } || records.first
          [user_id, [segment, record]] if record
        end
        .to_h
    end
    private_class_method :matches

    def initialize(configuration)
      @configuration = configuration
      @pulled =
        configuration
          .pulled_properties
          .map { |property| "#{property[:object]}.#{property[:name]}" }
          .to_set
    end

    def build(template, record)
      definition = @configuration.provider_definition
      {
        provider: @configuration.provider,
        icon: definition.icon,
        url: definition.record_url(record),
        badge: text(template.badge_property, record),
        heading: text(template.heading_property, record),
        subheading: text(template.subheading_property, record),
        highlight: text(template.highlight_property, record),
        tags: template.tag_properties.filter_map { |id| text(id, record) },
        details: template.detail_list.filter_map { |detail| detail_row(detail, record) },
        has_sections: sections(template, record).any?,
      }
    end

    def sections(template, record)
      template.section_list.filter_map do |section|
        fields = section[:properties].filter_map { |id| detail_row({ "property" => id }, record) }
        { title: section[:title], fields: } if fields.any?
      end
    end

    def values(record)
      @pulled.index_with { |id| text(id, record) }.compact
    end

    def detail_values(record)
      @pulled.index_with { |id| detail_value(id, record) }.compact_blank
    end

    private

    def text(id, record)
      return if @pulled.exclude?(id)
      object, name = id.split(".", 2)
      label = @configuration.property_label(object, name)
      return label if record.nil?
      value = stored_value(record, object, name)
      return(label if value.to_s == "true") if boolean?(object, name)
      @configuration.value_label(object, name, value).to_s if value.present?
    end

    def detail_row(detail, record)
      id = detail["property"]
      value = detail_value(id, record)
      return if value.blank?
      object, name = id.split(".", 2)
      { label: detail["label"].presence || @configuration.property_label(object, name), value: }
    end

    def detail_value(id, record)
      return if @pulled.exclude?(id)
      return I18n.t("discourse_crm.card.example_value") if record.nil?
      object, name = id.split(".", 2)
      value = stored_value(record, object, name)
      return @configuration.value_label(object, name, value).to_s unless boolean?(object, name)
      return if value.nil? || value == ""
      I18n.t(value.to_s == "true" ? "discourse_crm.card.yes" : "discourse_crm.card.no")
    end

    def stored_value(record, object, name)
      source = object == record.object ? record : record.company
      source.data[name] if source && source.object == object
    end

    def boolean?(object, name)
      @configuration.property_type(object, name) == "boolean"
    end
  end
end
