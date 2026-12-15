# frozen_string_literal: true

module Hubspot
  class ContactLink
    def initialize(account, user_id)
      @account = account
      @user_id = user_id
      @scope = { provider: "hubspot", account:, object: "contact", user_id: }
    end

    def outbound_id
      DiscourseCrm::RecordLink.live.where(**@scope, direction: "outbound").pick(:external_id)
    end

    def linked_id
      id = outbound_id
      return id if id
      inbound =
        DiscourseCrm::RecordLink
          .live
          .where(**@scope, direction: "inbound")
          .limit(2)
          .pluck(:external_id)
      inbound.first if inbound.one?
    end

    def save!(id, except_topic_id: nil)
      DiscourseCrm::RecordLink.transaction do
        previous_id = outbound_id
        DiscourseCrm::RecordLink.link!(**@scope, external_id: id)
        OutboundTopicsFlow.resume_for_authors([@user_id], except_topic_id:) if previous_id != id
        invalidate_fingerprints if previous_id && previous_id != id
        related_sync_states.where(error: MissingContact.name).update_all(
          fingerprint: nil,
          error: nil,
          error_at: nil,
        )
      end
    end

    def unlink!(id)
      DiscourseCrm::RecordLink.transaction do
        raise MissingContact unless DiscourseCrm::RecordLink.unlink!(**@scope, external_id: id)
        invalidate_fingerprints
      end
    end

    private

    def invalidate_fingerprints
      related_sync_states.update_all(fingerprint: nil)
    end

    def related_sync_states
      configurations =
        DiscourseCrm::SyncConfiguration.outbound.where(
          provider: "hubspot",
          account: @account,
          object: "contact",
        )
      DiscourseCrm::SyncState.where(configuration_id: configurations.select(:id), user_id: @user_id)
    end
  end
end
