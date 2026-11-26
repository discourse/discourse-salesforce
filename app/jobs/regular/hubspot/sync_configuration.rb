# frozen_string_literal: true

module Jobs
  module Hubspot
    class SyncConfiguration < ::Jobs::Base
      sidekiq_options retry: 5

      SEARCH_CURSOR_LIMIT = 10_000
      OVERLAP = 5.minutes

      def execute(args)
        configuration =
          ::DiscourseCrm::SyncConfiguration.active.inbound.find_by(
            id: args[:configuration_id],
            provider: "hubspot",
            object: "contact",
          )
        return unless configuration&.reason_enabled?(args[:reason])
        # A cursor belongs to the CRM account it was read from.
        return if args[:account] && args[:account] != configuration.account

        started_at = args[:started_at] ? Time.zone.parse(args[:started_at]) : Time.zone.now
        import = ::Hubspot::ContactImport.new(configuration, api: import_api)
        next_args = {
          configuration_id: configuration.id,
          account: configuration.account,
          reason: args[:reason],
          started_at: started_at.iso8601,
        }
        next_args[:history_result] = args[:history_result] if args[:history_result]
        configuration.refresh_property_metadata!(refresh: true) if args[:after].blank?
        since = search_window(configuration, args)
        page =
          if since
            import_api.search_contacts_modified_since(
              since,
              after: args[:after],
              properties: import.requested_properties,
            )
          else
            import_api.list_contacts(after: args[:after], properties: import.requested_properties)
          end
        results = page.fetch("results")
        reasons =
          import.import_page(results) do |imported_page|
            imported = imported_page.reasons(summarize_unchanged: args[:reason] == "scheduled")
            configuration.record_import_results(
              imported,
              scheduled_at: next_args[:started_at],
              errors: imported_page.destination_errors,
            )
            imported
          end
        if reasons.any?
          next_args[:history_result] = "recorded"
        elsif results.any?
          next_args[:history_result] ||= "no_matching_users"
        end

        next_after = page.dig("paging", "next", "after")
        if next_after.blank?
          # A full listing leaves out deleted contacts, so their links are removed here.
          if since.nil?
            import.unlink_unreturned(started_at) do |unlinked|
              configuration.record_import_results(unlinked, scheduled_at: next_args[:started_at])
            end
          end
          configuration.finish_pull(started_at, next_args[:history_result])
        elsif since && next_after.to_i >= SEARCH_CURSOR_LIMIT
          restart = restart_window(results, since)
          Jobs.enqueue(::Jobs::Hubspot::SyncConfiguration, **next_args, since: restart.iso8601)
        else
          Jobs.enqueue(
            ::Jobs::Hubspot::SyncConfiguration,
            **next_args.merge(after: next_after, since: since&.iso8601).compact,
          )
        end
      rescue ::DiscourseCrm::RecordImport::Paused
        nil
      rescue ::Hubspot::RateLimited => error
        ::Hubspot::SyncActivity.record_failure(configuration, nil, error)
        Jobs.enqueue_in(
          error.retry_after,
          ::Jobs::Hubspot::SyncConfiguration,
          args.to_h.symbolize_keys,
        )
      rescue => error
        configuration&.record_result(error: error)
        unless error.is_a?(Discourse::InvalidParameters) ||
                 error.is_a?(::Hubspot::DailyQuotaExceeded)
          raise
        end
        Rails.logger.warn(
          "HubSpot import stopped: configuration_id=#{args[:configuration_id]} error=#{error.class.name}",
        )
      end

      private

      def import_api
        @import_api ||= ::Hubspot::Api.new
      end

      def search_window(configuration, args)
        return if args[:reason] == "backfill"
        return Time.zone.parse(args[:since]) if args[:since]
        return if args[:after]
        configuration.last_synced_at && configuration.last_synced_at - OVERLAP
      end

      def restart_window(results, since)
        value = results.last&.dig("properties", ::Hubspot::Api::LAST_MODIFIED_PROPERTY)
        restart = value.present? ? Time.zone.parse(value) : nil
        if restart.nil? || restart <= since
          raise ::Hubspot::InvalidApiResponse.new(
                  "Contact search limit reached without a later modified date",
                )
        end
        restart
      end
    end
  end
end
