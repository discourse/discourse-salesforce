# frozen_string_literal: true

module DiscourseCrm
  class SyncAttemptSerializer < ApplicationSerializer
    attributes :id,
               :configuration,
               :user_id,
               :username,
               :provider,
               :direction,
               :outcome,
               :reason,
               :created_at,
               :failure_reason,
               :rejected_email,
               :summary_count

    attribute :crm_object, key: :object

    attributes :post_url, :post_label, :retryable_post, :synced_later

    attributes :can_reconcile_case_write, :can_reconcile_ticket_write

    def can_reconcile_ticket_write
      Hubspot::TicketReconciliation.available?(object)
    end

    def can_reconcile_case_write
      Salesforce::CaseReconciliation.available?(object)
    end

    def post_url
      object.post&.full_url
    end

    def include_post_url?
      object.post_id.present?
    end

    def post_label
      post = object.post
      return unless post
      "#{post.topic&.title} ##{post.post_number}"
    end

    alias include_post_label? include_post_url?

    def retryable_post
      object.retryable_post?
    end

    def include_synced_later?
      object[:synced_later] == true
    end

    alias include_retryable_post? include_post_url?

    def include_summary_count?
      %w[
        unchanged_summary
        still_missing_summary
        missing_companies_summary
        skipped_converted_summary
      ].include?(object.reason)
    end

    def summary_count
      object.diagnostics.fetch("count")
    end

    def include_failure_reason?
      object.outcome == "failed"
    end

    alias include_rejected_email? include_failure_reason?

    def failure_reason
      FailureReason.for(object)
    end

    def rejected_email
      values = object.diagnostics["rejected_values"]
      return unless values.is_a?(Array) && values.size == 1
      rejected = values.first
      return unless rejected.is_a?(Hash) && rejected["property"] == "email"
      email = rejected["value"]
      if email.is_a?(String) &&
           object.user&.user_emails&.any? { |address| address.email.casecmp?(email) }
        email
      end
    end

    def crm_object
      object.object
    end

    def configuration
      object.configuration&.slice(:id, :name, :kind)
    end

    def username
      object.user&.username
    end
  end
end
