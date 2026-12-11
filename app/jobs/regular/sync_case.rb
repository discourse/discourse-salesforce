# frozen_string_literal: true

module ::Jobs
  class SyncCase < ::Jobs::Base
    def execute(args)
      return unless SiteSetting.salesforce_enabled

      topic = Topic.find_by(id: args[:topic_id])
      return unless topic
      if args[:configuration_id]
        ::Salesforce::Case.sync!(
          topic,
          configuration_id: args[:configuration_id].to_i,
          refresh: args[:refresh] == true,
        )
        return
      end
      sync_tags = SiteSetting.salesforce_automatic_case_sync_tags.split("|")
      return if !topic.has_salesforce_case && sync_tags.intersection(topic.tags.pluck(:name)).empty?

      begin
        ::Salesforce::Case.sync!(topic)
      rescue Salesforce::InvalidCredentials
      end
    rescue ::Salesforce::CaseDelivery::Unconfirmed
      # An administrator must reconcile this write before delivery can resume.
      nil
    end
  end
end
