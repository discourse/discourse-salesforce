# frozen_string_literal: true

module Salesforce
  class CaseReconciliation
    class Conflict < StandardError
    end

    def self.available?(attempt)
      return false unless attempt.error_class == CaseDelivery::Unconfirmed.name && attempt.post
      configuration = attempt.configuration
      unless configuration&.provider == "salesforce" && configuration.kind == "topics" &&
               configuration.active? && !configuration.connection_changed? && SyncProvider.enabled?
        return false
      end
      post = attempt.post
      topic = post.topic
      unless topic && !topic.private_message? &&
               topic.salesforce_case_configuration_id == configuration.id.to_s &&
               topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD] == configuration.account
        return false
      end
      marker = attempt.pending_case_write
      marker.present? && ["true", configuration.account].include?(marker.value) &&
        marker.created_at <= attempt.created_at
    end

    def self.resolve!(attempt, remote_id:, confirmed_absent:)
      post = attempt.post
      raise Conflict unless post
      CaseDelivery.with_topic_lock(post.topic_id) do
        attempt.reload
        raise Conflict unless available?(attempt)
        resolve_post!(attempt.post, attempt.configuration, remote_id:, confirmed_absent:)
      end
    end

    def self.resolve_from_task!(post, remote_id:, confirmed_absent:)
      CaseDelivery.with_topic_lock(post.topic_id) do
        post.reload
        raise Conflict unless SiteSetting.salesforce_enabled && post.topic
        raise Conflict if post.trashed? && post.is_first_post?
        owner_id = post.topic.salesforce_case_configuration_id
        if owner_id && post.is_first_post?
          account = post.topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD]
          raise Conflict if account.blank? || account != SyncProvider.account
          owner = DiscourseCrm::SyncConfiguration.find_by(id: owner_id)
          if owner
            raise Conflict if owner.active? || post.topic.private_message?
            raise Conflict unless owner.flow == OutboundTopicsFlow && owner.account == account
          end
        elsif owner_id
          raise Conflict unless Case.exists?(topic_id: post.topic_id)
          if !post.trashed? && SyncProvider.enabled? && !post.topic.private_message? &&
               OutboundTopicsFlow.configurations.exists?(id: owner_id)
            raise Conflict
          end
        end
        marker = post.custom_fields[CaseDelivery::PENDING_FIELD]
        raise Conflict if marker.blank? || (marker != "true" && marker != SyncProvider.account)
        CaseDelivery.check_account!(post.topic)
        resolve_post!(
          post,
          nil,
          remote_id:,
          confirmed_absent:,
          resume: owner_id.blank? && !post.trashed?,
        )
      end
    end

    def self.resolve_post!(post, configuration, remote_id:, confirmed_absent:, resume: true)
      raise Conflict if post.is_first_post? && Case.exists?(topic_id: post.topic_id)
      raise Conflict if post.custom_fields[CaseComment::ID_FIELD].present?
      if confirmed_absent && remote_id.blank?
        PostCustomField.transaction do
          CaseDelivery.clear_pending(post)
          next :cleared unless resume
          if configuration
            configuration.flow.retry_post(post, configuration) || :cleared
          elsif !post.is_first_post?
            Jobs.enqueue(:create_case_comment, post_id: post.id)
          end
        end
      elsif remote_id.present? && !confirmed_absent
        unless Associations::ID_PATTERN.match?(remote_id)
          raise Discourse::InvalidParameters.new(:remote_id)
        end
        object = post.is_first_post? ? "Case" : "CaseComment"
        account =
          configuration&.account || post.topic.custom_fields[OutboundTopicsFlow::ACCOUNT_FIELD] ||
            SyncProvider.account
        api = Api.new
        raise Conflict unless SyncProvider.account == account
        data = api.get("sobjects/#{object}/#{remote_id}")
        raise Conflict unless data.is_a?(Hash) && Associations.matching_id?(data["Id"], remote_id)
        api.cache_case_stages if post.is_first_post?
        raise Conflict unless SyncProvider.account == account
        Case.transaction do
          result = post.is_first_post? ? adopt_case!(post, data) : adopt_comment!(post, data)
          CaseDelivery.clear_pending(post)
          CaseDelivery.track(configuration, post) { result }
        end
        if resume && post.is_first_post?
          Jobs.enqueue(
            :sync_case_comments,
            topic_id: post.topic_id,
            configuration_id: configuration&.id,
          )
        end
      else
        raise Discourse::InvalidParameters.new(:remote_id)
      end
    end
    private_class_method :resolve_post!

    def self.post_link?(line, post)
      %r{\A#{Regexp.escape(Discourse.base_url)}/t/[^/?#]+/#{post.topic_id}/#{post.post_number}\z}.match?(
        line.to_s.strip,
      )
    end
    private_class_method :post_link?

    def self.adopt_case!(post, data)
      raise Conflict if data["Status"].blank? || data["CaseNumber"].blank?
      raise Conflict unless post_link?(data["Description"].to_s.lines.first, post)
      raise Conflict if Case.exists?(uid: data.fetch("Id"))
      record =
        Case.new(
          topic: post.topic,
          uid: data.fetch("Id"),
          contact_id: data["ContactId"],
          subject: data["Subject"],
          description: data["Description"],
        )
      post.topic.upsert_custom_fields("has_salesforce_case" => true)
      record.apply_status!(data)
      :case_adopted
    end
    private_class_method :adopt_case!

    def self.adopt_comment!(post, data)
      parent = Case.find_by(topic_id: post.topic_id)
      unless parent && Associations.matching_id?(data["ParentId"], parent.uid) &&
               post_link?(data["CommentBody"].to_s.lines.last, post)
        raise Conflict
      end
      post.upsert_custom_fields(CaseComment::ID_FIELD => data.fetch("Id"))
      :comment_adopted
    end
    private_class_method :adopt_comment!
  end
end
