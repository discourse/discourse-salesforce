# frozen_string_literal: true

module ::Salesforce
  class CaseComment < FeedItem
    ID_FIELD = "salesforce_case_comment_id"

    def create!
      CaseDelivery.with_topic_lock(post.topic_id) do
        post.reload
        return if post.custom_fields[ID_FIELD].present?
        return unless Case.exists?(topic_id: post.topic_id, uid: parent_id)
        owner_id = post.topic.salesforce_case_configuration_id
        return if owner_id && post.topic.private_message?
        configuration = OutboundTopicsFlow.configurations.find_by(id: owner_id) if owner_id
        return if owner_id && !configuration
        CaseDelivery.track(configuration, post, creating: true) do
          result = super
          result == :created ? :comment_created : result
        end
      end
    end

    def save_remote_record(api)
      CaseDelivery.check_account!(post.topic)
      CaseDelivery.create(post) { super }
    end

    def payload
      {
        CommentBody:
          "@#{post.user.username}: #{PostContent.body_for(post, max_length: 3_500)}\n\n#{post.full_url}",
        ParentId: parent_id,
        IsPublished: SiteSetting.salesforce_feed_item_visibility == "AllUsers",
      }
    end
  end
end
