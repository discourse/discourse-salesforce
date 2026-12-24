# frozen_string_literal: true

module DiscourseCrm
  class SyncConfigurationSerializer < ApplicationSerializer
    attributes :id,
               :name,
               :kind,
               :provider,
               :direction,
               :schedule,
               :backfill,
               :group_ids,
               :groups,
               :mappings,
               :connection_changed,
               :active,
               :sync_status,
               :segment_count,
               :card_template_count
    # AMS reserves `object` for the serialized record, so the CRM object name needs a key alias.
    attribute :crm_object, key: :object

    attributes :tags, :category_ids, :create_contact

    attribute :convert_lead

    def include_convert_lead?
      include_tags? && object.provider == "salesforce"
    end

    def tags
      names = @options[:tag_names] || Tag.where(id: object.tag_ids).pluck(:id, :name).to_h
      object.tag_ids.map do |id|
        { id: id, name: names[id] || I18n.t("discourse_crm.deleted_tag", id: id) }
      end
    end

    def include_tags?
      object.kind == "topics"
    end

    alias include_category_ids? include_tags?
    alias include_create_contact? include_tags?

    def crm_object
      object.object
    end

    def group_ids
      sorted_groups.map(&:id)
    end

    def groups
      sorted_groups.map(&:name)
    end

    def connection_changed
      object.connection_changed?
    end

    def segment_count
      object.segments.count
    end

    def include_segment_count?
      object.inbound?
    end

    def card_template_count
      counts = @options[:card_template_counts]
      counts ? counts.fetch(object.id, 0) : object.card_templates.count
    end

    alias include_card_template_count? include_segment_count?

    private

    def sorted_groups
      @sorted_groups ||= object.groups.sort_by(&:name)
    end
  end
end
