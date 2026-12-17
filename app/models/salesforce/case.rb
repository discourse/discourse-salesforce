# frozen_string_literal: true

module ::Salesforce
  class Case < ::ActiveRecord::Base
    self.table_name = "salesforce_cases"

    class PendingReply < StandardError
    end

    class ConfigurationUnavailable < StandardError
    end

    belongs_to :topic

    def generate!(configuration:, manual:, deleted_owner_id: nil)
      api = Salesforce::Api.new
      CaseDelivery.check_account!(topic)
      if !configuration && Associations.foreign_person_link?(topic.user_id, contact_id)
        raise ConfigurationUnavailable
      end
      fields = payload
      CaseDelivery.create(topic.first_post, configuration:, manual:) do
        self.uid = api.create_record("Case", fields)
        self.class.transaction do
          save!
          if deleted_owner_id
            TopicCustomField.where(
              topic_id: topic.id,
              name: OutboundTopicsFlow::CONFIGURATION_FIELD,
              value: deleted_owner_id,
            ).delete_all
            topic.reload
          end
          topic.upsert_custom_fields("has_salesforce_case" => true)
        end
      end
    end

    def sync!
      api = Salesforce::Api.new
      CaseDelivery.check_account!(topic)
      data = api.get("sobjects/Case/#{self.uid}")
      api.cache_case_stages
      CaseDelivery.check_account!(topic)
      apply_status!(data)
    end

    def apply_status!(data)
      self.number = data["CaseNumber"]
      self.status = data["Status"]
      self.last_synced_at = Time.zone.now
      save!

      if SiteSetting.tagging_enabled
        topic = Topic.find_by(id: topic_id)
        return if topic.blank?

        tags = []
        if SiteSetting.salesforce_case_tag_name.present?
          tags << SiteSetting.salesforce_case_tag_name
        end
        if SiteSetting.salesforce_case_status_tag_enabled
          tags << "#{SiteSetting.salesforce_case_status_tag_prefix}-#{self.status.downcase}"
        end

        if tags.present?
          existing_tag_names = topic.tags.pluck(:name)
          if SiteSetting.salesforce_case_status_tag_enabled
            existing_tag_names.reject! do |tag_name|
              tag_name.start_with?("#{SiteSetting.salesforce_case_status_tag_prefix}-")
            end
          end

          tag_names = (existing_tag_names + tags).uniq
          if tag_names.size <= SiteSetting.max_tags_per_topic
            DiscourseTagging.tag_topic_by_names(
              topic,
              Guardian.new(Discourse.system_user),
              tag_names,
            )
          end
        end
      end

      MessageBus.publish("/topic/#{topic_id}", reload_topic: true)
    end

    def unlink!
      CaseDelivery.with_topic_lock(topic_id) { unlink_local! }
    end

    def unlink_local!
      with_lock do
        posts = Post.with_deleted.where(topic_id: topic_id)
        linked = PostCustomField.where(post_id: posts.select(:id), name: CaseComment::ID_FIELD)
        pending =
          PostCustomField.where(
            post_id: posts.where.not(post_number: 1).select(:id),
            name: CaseDelivery::PENDING_FIELD,
          )
        # A worker can stop after saving the comment ID but before clearing its marker.
        confirmed = linked.where.not(value: [nil, ""]).select(:post_id)
        raise PendingReply if pending.where.not(post_id: confirmed).exists?

        pending.where(post_id: confirmed).delete_all
        if uid.present?
          PostCustomField.where(
            post_id: posts.where(post_number: 1).select(:id),
            name: CaseDelivery::PENDING_FIELD,
          ).delete_all
        end
        PostCustomField.where(
          post_id: posts.select(:id),
          name: CaseDelivery::WARNING_FIELD,
        ).delete_all
        linked.delete_all
        TopicCustomField.where(
          topic_id: topic_id,
          name: ::CaseMixin::HAS_SALESFORCE_CASE,
        ).delete_all

        owner_id = topic.salesforce_case_configuration_id
        trigger_tags = SiteSetting.salesforce_automatic_case_sync_tags.split("|")
        if owner_id
          owner = OutboundTopicsFlow.configurations.find_by(id: owner_id)
          trigger_tags.concat(owner.tag_names) if owner
        end
        TopicCustomField.where(
          topic_id: topic_id,
          name: [OutboundTopicsFlow::CONFIGURATION_FIELD, OutboundTopicsFlow::ACCOUNT_FIELD],
        ).delete_all
        old_tag_names = topic.tags.pluck(:name)
        removed_tag_names =
          old_tag_names.select do |name|
            name == SiteSetting.salesforce_case_tag_name || trigger_tags.include?(name) ||
              (
                SiteSetting.salesforce_case_status_tag_enabled &&
                  name.start_with?("#{SiteSetting.salesforce_case_status_tag_prefix}-")
              )
          end
        if removed_tag_names.present?
          topic.tags = topic.tags.where.not(name: removed_tag_names)
          topic.tags_changed = true
          DiscourseEvent.trigger(
            :topic_tags_changed,
            topic,
            old_tag_names: old_tag_names,
            new_tag_names: topic.tags.map(&:name),
            user: Discourse.system_user,
          )
        end

        destroy!
      end

      MessageBus.publish("/topic/#{topic_id}", reload_topic: true)
    end

    private :unlink_local!

    CASE_ID_FIELD = "salesforce_case_id"

    def self.sync!(topic, acting_user: nil, configuration_id: nil, refresh: true)
      created = nil
      sync_comments = false
      owner_id = nil
      CaseDelivery.with_topic_lock(topic.id) do
        topic.reload
        owner_id = topic.salesforce_case_configuration_id
        return if owner_id && topic.private_message?
        configuration = OutboundTopicsFlow.configurations.find_by(id: owner_id) if owner_id
        return if configuration_id && configuration&.id != configuration_id
        return if owner_id && !configuration && !acting_user

        record = find_or_initialize_by(topic_id: topic.id)
        return record if record.persisted? && !refresh && record.last_synced_at
        deleted_owner_id = owner_id if record.new_record? && !configuration
        if deleted_owner_id
          if DiscourseCrm::SyncConfiguration.exists?(id: deleted_owner_id)
            raise ConfigurationUnavailable
          end
          account = topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD]
          raise ConfigurationUnavailable if account.blank? || account != SyncProvider.account
        end
        if configuration && record.new_record? && !acting_user
          return unless configuration.matches_topic_scope?(topic.tag_ids, topic.category_id)
        end

        CaseDelivery.track(configuration, topic.first_post, creating: record.new_record?) do
          CaseDelivery.check_account!(topic)
          if record.new_record?
            unless record.create_from_topic!(configuration:, acting_user:, deleted_owner_id:)
              next :skipped_waiting_for_email if configuration.create_contact?
              next :skipped_waiting_for_contact
            end
            owner_id = record.topic.salesforce_case_configuration_id
            created = record
            sync_comments = true
          end
          record.sync!
          sync_comments = true if configuration_id && refresh
          created ? :case_created : :case_refreshed
        rescue ConfigurationUnavailable
          raise if acting_user
          nil
        end
        record if record.persisted?
      end
    ensure
      if sync_comments
        Jobs.enqueue(:sync_case_comments, topic_id: topic.id, configuration_id: owner_id&.to_i)
      end
      DiscourseEvent.trigger(:salesforce_case_created, created, acting_user: acting_user) if created
    end

    def create_from_topic!(configuration:, acting_user:, deleted_owner_id:)
      if configuration
        self.contact_id =
          self.class.guided_contact_id_for(topic.first_post, configuration, acting_user:)
        return false if contact_id.blank?
      else
        self.contact_id =
          self.class.contact_id_for(topic.user, acting_user:) ||
            SiteSetting.salesforce_default_contact_id_for_case_sync.presence
      end
      post = topic.first_post
      description = "#{post.full_url}\n\n#{PostContent.body_for(post, max_length: 30_000)}"
      self.subject = topic.title
      self.description = description
      begin
        generate!(configuration:, manual: acting_user.present?, deleted_owner_id:)
      rescue InvalidApiResponse => error
        unless configuration && error.sync_activity_diagnostics[:codes] == ["ENTITY_IS_DELETED"]
          raise
        end

        Associations.reconcile_case_contact!(topic.user, contact_id, configuration)
        self.contact_id =
          self.class.guided_contact_id_for(topic.first_post, configuration, acting_user:)
        return false if contact_id.blank?
        generate!(configuration:, manual: acting_user.present?)
      end
      true
    end

    def self.guided_contact_id_for(post, configuration, acting_user:)
      user = post.topic.user
      links =
        DiscourseCrm::RecordLink.live.where(
          provider: "salesforce",
          object: "Contact",
          user_id: user.id,
        )
      outbound = links.where(direction: "outbound")
      current_links = outbound.where(account: configuration.account)
      linked_id = current_links.pick(:external_id)
      return linked_id if linked_id
      legacy_id = user.salesforce_contact_id.presence
      if legacy_id &&
           !Associations.foreign_person_link?(user.id, legacy_id, account: configuration.account)
        return legacy_id
      end
      pulled_ids =
        links
          .where(account: configuration.account, direction: "inbound")
          .limit(2)
          .pluck(:external_id)
      return pulled_ids.first if pulled_ids.one?
      raise AmbiguousEmailMatch.new("Contact") if pulled_ids.many?
      return unless configuration.create_contact?
      raise Discourse::InvalidParameters.new(:salesforce_instance_url) if legacy_id
      check_owner =
        lambda do
          unless OutboundTopicsFlow.current_owner?(
                   post.topic_id,
                   configuration,
                   manual: acting_user.present?,
                   create_contact: true,
                 )
            raise ConfigurationUnavailable
          end
        end
      Contact.create!(
        user,
        acting_user:,
        check_access: check_owner,
        require_verified_email: true,
        account: configuration.account,
        source_topic_id: post.topic_id,
      ) do
        if configuration.convert_lead?
          CaseLeadConversion.convert!(user, post, configuration, acting_user:)
        end
      end || DiscourseCrm::RecordLink.uncached { current_links.pick(:external_id) }
    end

    def self.contact_id_for(user, acting_user: nil)
      return user.salesforce_contact_id if user.salesforce_contact_id

      if SiteSetting.salesforce_skip_contact_creation_on_case_sync
        nil
      else
        Contact.create!(user, acting_user: acting_user)
      end
    end

    private

    def payload
      default = { ContactId: self.contact_id, Subject: self.subject, Description: self.description }
      origin = SiteSetting.salesforce_case_origin
      default[:Origin] = origin if origin.present?

      DiscoursePluginRegistry.apply_modifier(:salesforce_case_payload, default, topic)
    end
  end
end

# == Schema Information
#
# Table name: salesforce_cases
#
#  id             :bigint           not null, primary key
#  description    :string
#  last_synced_at :datetime
#  number         :string
#  status         :string
#  subject        :string
#  uid            :string
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  contact_id     :string
#  topic_id       :integer          not null
#
# Indexes
#
#  index_salesforce_cases_on_uid  (uid)
#
