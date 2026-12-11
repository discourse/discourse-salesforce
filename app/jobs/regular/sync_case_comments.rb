# frozen_string_literal: true

module ::Jobs
  class SyncCaseComments < ::Jobs::Base
    def execute(args)
      return unless SiteSetting.salesforce_enabled

      topic_id = args[:topic_id]
      post_id = args[:post_id]
      return if topic_id.blank?

      salesforce_case = ::Salesforce::Case.find_by(topic_id: topic_id)
      topic = salesforce_case&.topic
      return unless topic
      owner_id = topic.salesforce_case_configuration_id
      return if owner_id && topic.private_message?
      return if args[:configuration_id] && owner_id != args[:configuration_id].to_s

      posts =
        Post
          .joins(
            "LEFT JOIN post_custom_fields ON posts.id = post_custom_fields.post_id AND post_custom_fields.name = '#{::Salesforce::CaseComment::ID_FIELD}'",
          )
          .where(topic_id: topic_id, post_type: Post.types[:regular])
          .where("post_custom_fields.value IS NULL")
          .where.not(post_number: 1)
      posts = posts.where(id: post_id) if post_id.present?

      if owner_id
        posts.find_each do |post|
          Jobs.enqueue(:create_case_comment, post_id: post.id, configuration_id: owner_id.to_i)
        end
      else
        posts.find_each do |post|
          ::Salesforce::CaseComment.new(salesforce_case.uid, post).create!
        rescue ::Salesforce::CaseDelivery::Unconfirmed
          next
        end
      end
    end
  end
end
