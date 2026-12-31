# frozen_string_literal: true

module ::Salesforce
  class SyncProvider
    def self.key
      "salesforce"
    end

    def self.icon
      "fab-salesforce"
    end

    def self.record_url(record)
      "#{record.account.chomp("/")}/#{record.external_id}"
    end

    def self.failure_reason_class
      FailureReason
    end

    def self.account
      SiteSetting.salesforce_instance_url
    end

    def self.enabled?
      SiteSetting.salesforce_enabled && SiteSetting.enable_guided_sync_configuration
    end

    def self.credentials?
      Api.has_credentials?
    end

    def self.flows
      [OutboundUsersFlow, InboundUsersFlow, OutboundTopicsFlow]
    end

    def self.flow(direction, kind)
      flows.find { |flow| flow.direction == direction && flow.kind == kind }
    end
  end
end
