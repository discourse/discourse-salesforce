# frozen_string_literal: true

module ::Salesforce
  # Pulls the Leads or Contacts of one configuration. Pages are ordered by modification
  # time and Id, and each page continues after the last record it returned, so a long
  # pull has no query cursor that could expire between jobs.
  class RecordImport
    PAGE_SIZE = 200
    MODIFIED_FIELD = "SystemModstamp"

    # `last` is false while Salesforce may hold more records; it can return fewer than
    # PAGE_SIZE records in a batch and report the rest through `done`.
    Batch = Data.define(:records, :last)

    def initialize(configuration, api: Api.new)
      if configuration.connection_changed?
        raise Discourse::InvalidParameters.new(:salesforce_instance_url)
      end
      @configuration = configuration
      @api = api
      @records = DiscourseCrm::RecordImport.new(configuration)
    end

    # Records modified at or after `since`, continuing after the `after` cursor.
    def fetch_page(since: nil, after: nil)
      conditions = []
      conditions << "#{MODIFIED_FIELD} >= #{soql_time(since)}" if since
      if after
        modified, id = after
        conditions << "(#{MODIFIED_FIELD} > #{soql_time(modified)} OR " \
          "(#{MODIFIED_FIELD} = #{soql_time(modified)} AND Id > #{quoted(id)}))"
      end
      # Deleted and merged-away records come back too, so their links are removed.
      result =
        @api.query(
          "#{select} #{where(conditions)}ORDER BY #{MODIFIED_FIELD}, Id LIMIT #{PAGE_SIZE}",
          include_deleted: true,
        )
      records = result.fetch("records")
      last = records.empty? || (result["done"] != false && records.size < PAGE_SIZE)
      Batch.new(records:, last:)
    end

    def cursor(records)
      last = records.last
      [last.fetch(MODIFIED_FIELD), last.fetch("Id")]
    end

    def import_page(records, all_user_records: false)
      DiscourseCrm::Record.transaction do
        page = @records.store(records.map { |record| entry(record) }, all_user_records:)
        result = block_given? ? yield(page) : page
        if @configuration.object == "Contact"
          affected_users = all_user_records ? page.links.pluck(:user_id) : page.changed_user_ids
          OutboundTopicsFlow.resume_for_authors(affected_users | page.removed_user_ids)
        end
        result
      end
    end

    def import_user(user)
      emails = user.emails.map { |email| quoted(email) }.join(",")
      # Every match is needed, since links to records not returned are removed.
      records = @api.query_all("#{select} WHERE Email IN (#{emails})")
      import_page(records, all_user_records: true) do |page|
        reasons = @records.user_reasons(user.id, page)
        yield reasons, page if block_given?
        reasons
      end
    end

    def unlink_unreturned(started_at)
      @records.unlink_unreturned(started_at) do |unlinked|
        OutboundTopicsFlow.resume_for_authors(unlinked.keys) if @configuration.object == "Contact"
        yield unlinked if block_given?
      end
    end

    private

    # A deleted record, or a converted Lead that lives on as a Contact, no longer matches
    # anyone here.
    def entry(record)
      DiscourseCrm::RecordImport::Entry.new(
        id: record.fetch("Id"),
        email: record["IsDeleted"] || record["IsConverted"] ? nil : record["Email"],
        modified: record[MODIFIED_FIELD],
        properties: record.except("attributes"),
        company_id: nil,
      )
    end

    def select
      fields = ["Id", "Email", "IsDeleted", MODIFIED_FIELD, *@configuration.record_sources]
      fields << "IsConverted" if @configuration.object == "Lead"
      "SELECT #{fields.uniq.join(", ")} FROM #{@configuration.object}"
    end

    def where(conditions)
      conditions.empty? ? "" : "WHERE #{conditions.join(" AND ")} "
    end

    def soql_time(value)
      Time.zone.parse(value.to_s).utc.strftime("%Y-%m-%dT%H:%M:%SZ")
    end

    def quoted(value)
      "'#{Person.escape_soql_string(value)}'"
    end
  end
end
