# frozen_string_literal: true

module DiscourseCrm
  class CardTemplate < ActiveRecord::Base
    self.table_name = "crm_card_templates"

    PROPERTY_SLOTS = %i[
      badge_property
      heading_property
      subheading_property
      highlight_property
    ].freeze
    DETAIL_KEYS = %w[property label].freeze
    SECTION_KEYS = %w[title fields].freeze
    FIELD_KEYS = %w[property].freeze
    MAX_TAGS = 5
    MAX_DETAILS = 4
    MAX_SECTIONS = 10
    MAX_SECTION_FIELDS = 20
    MAX_NAME_LENGTH = 60
    MAX_LABEL_LENGTH = 40
    MAX_SECTION_TITLE_LENGTH = 60
    UNSUPPORTED_GROUP_IDS = [
      Group::AUTO_GROUPS[:everyone],
      Group::AUTO_GROUPS[:anonymous_users],
    ].freeze

    belongs_to :configuration, class_name: "DiscourseCrm::SyncConfiguration"
    has_many :segments,
             class_name: "DiscourseCrm::Segment",
             foreign_key: :card_template_id,
             dependent: :nullify

    validates :configuration, presence: true
    validates :name, presence: true, length: { maximum: MAX_NAME_LENGTH }
    validate :configuration_is_a_pull
    validate :slots_shape
    validate :tags_shape
    validate :details_shape
    validate :sections_shape
    validate :groups_shape
    validate :properties_are_pulled

    def self.available_groups
      Group
        .where.not(id: UNSUPPORTED_GROUP_IDS)
        .order(:name)
        .pluck(:id, :name)
        .map { |id, name| { id:, name: } }
    end

    def self.segment_counts
      Segment.with_card.group(:card_template_id).count
    end

    def visible_to?(user)
      return false if user.blank?
      group_ids.empty? ? user.admin? : user.in_any_groups?(group_ids)
    end

    def detail_list
      details.is_a?(Array) ? details.select { |detail| detail.is_a?(Hash) } : []
    end

    def section_list
      sections.map do |section|
        { title: section["title"], properties: section["fields"].map { |field| field["property"] } }
      end
    end

    def property_ids
      [
        *PROPERTY_SLOTS.map { |slot| public_send(slot) },
        *Array(tag_properties),
        *detail_list.map { |detail| detail["property"] },
        *section_list.flat_map { |section| section[:properties] },
      ].compact.uniq
    end

    def missing_properties(pulled)
      pulled_ids = pulled.map { |property| "#{property[:object]}.#{property[:name]}" }
      property_ids - pulled_ids
    end

    def connection_changed?
      configuration.connection_changed?
    end

    private

    def configuration_is_a_pull
      return if !configuration || (configuration.inbound? && configuration.kind == "users")
      errors.add(:configuration_id, :not_pull)
    end

    def slots_shape
      PROPERTY_SLOTS.each do |slot|
        value = public_send(slot)
        errors.add(slot, :invalid) unless value.nil? || property_id?(value)
      end
    end

    def tags_shape
      unless tag_properties.is_a?(Array) && tag_properties.all? { |id| property_id?(id) } &&
               tag_properties.uniq.size == tag_properties.size
        return errors.add(:tag_properties, :invalid)
      end
      errors.add(:tag_properties, :too_many, count: MAX_TAGS) if tag_properties.size > MAX_TAGS
    end

    def details_shape
      unless details.is_a?(Array) && details.all? { |detail| detail_valid?(detail) } &&
               details.map { |detail| detail["property"] }.uniq.size == details.size
        return errors.add(:details, :invalid, count: MAX_LABEL_LENGTH)
      end
      errors.add(:details, :too_many, count: MAX_DETAILS) if details.size > MAX_DETAILS
    end

    def detail_valid?(detail)
      detail.is_a?(Hash) && (detail.keys - DETAIL_KEYS).empty? &&
        property_id?(detail["property"]) && detail["label"].is_a?(String) &&
        detail["label"].length <= MAX_LABEL_LENGTH
    end

    def sections_shape
      unless sections.is_a?(Array) && sections.all? { |section| section_valid?(section) }
        return(
          errors.add(
            :sections,
            :invalid,
            count: MAX_SECTION_TITLE_LENGTH,
            fields: MAX_SECTION_FIELDS,
          )
        )
      end
      errors.add(:sections, :too_many, count: MAX_SECTIONS) if sections.size > MAX_SECTIONS
    end

    def section_valid?(section)
      return false unless section.is_a?(Hash) && (section.keys - SECTION_KEYS).empty?
      title, fields = section.values_at("title", "fields")
      return false unless title.is_a?(String) && title.length <= MAX_SECTION_TITLE_LENGTH
      return false unless fields.is_a?(Array) && fields.size.between?(1, MAX_SECTION_FIELDS)
      fields.all? do |field|
        field.is_a?(Hash) && (field.keys - FIELD_KEYS).empty? && property_id?(field["property"])
      end && fields.uniq.size == fields.size
    end

    def groups_shape
      ids = Array(group_ids)
      added = ids - Array(group_ids_in_database)
      if ids.any? { |id| !id.is_a?(Integer) || UNSUPPORTED_GROUP_IDS.include?(id) } ||
           ids.uniq.size != ids.size || Group.where(id: added).count != added.size
        errors.add(:group_ids, :invalid)
      end
    end

    def properties_are_pulled
      return if !configuration || errors.any?
      missing = missing_properties(configuration.pulled_properties) - property_ids_in_database
      errors.add(:base, :property_not_pulled, property: missing.first) if missing.any?
    end

    def property_ids_in_database
      [
        *PROPERTY_SLOTS.map { |slot| attribute_in_database(slot) },
        *Array(tag_properties_in_database),
        *Array(details_in_database).map { |detail| detail["property"] },
        *Array(sections_in_database).flat_map do |section|
          section["fields"].map { |field| field["property"] }
        end,
      ].compact
    end

    def property_id?(value)
      value.is_a?(String) && value.match?(/\A[^.\s]+\.\S+\z/)
    end
  end
end

# == Schema Information
#
# Table name: crm_card_templates
#
#  id                  :bigint           not null, primary key
#  badge_property      :string
#  details             :jsonb            not null
#  group_ids           :integer          default([]), not null, is an Array
#  heading_property    :string
#  highlight_property  :string
#  name                :string           not null
#  sections            :jsonb            not null
#  subheading_property :string
#  tag_properties      :jsonb            not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  configuration_id    :bigint           not null
#
# Indexes
#
#  index_crm_card_templates_on_configuration_id  (configuration_id)
#
