# frozen_string_literal: true

module Jobs
  # Jobs already queued under the Salesforce name still use the shared dispatcher.
  class SyncSalesforceTopics < ::Jobs::DiscourseCrm::SyncOutboundTopics
  end
end
