# frozen_string_literal: true

module ::Jobs
  class CreateCaseComment < ::Jobs::Base
    def execute(args)
      return unless SiteSetting.salesforce_enabled

      post_id = args[:post_id]
      return if post_id.blank?

      post = Post.find_by(id: post_id, post_type: Post.types[:regular])
      if post.blank? || post.is_first_post? ||
           post.custom_fields[::Salesforce::CaseComment::ID_FIELD].present?
        return
      end

      topic = post.topic
      owner_id = topic&.salesforce_case_configuration_id
      return if args[:configuration_id] && owner_id != args[:configuration_id].to_s
      salesforce_case = topic&.salesforce_case
      return unless salesforce_case

      begin
        ::Salesforce::CaseComment.new(salesforce_case.uid, post).create!
      rescue Salesforce::InvalidCredentials
        raise if owner_id
      end
    rescue ::Salesforce::CaseDelivery::Unconfirmed
      # An administrator must reconcile this write before delivery can resume.
      nil
    end
  end
end
