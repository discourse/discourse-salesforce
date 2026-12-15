# frozen_string_literal: true

module Hubspot
  class TicketDelivery
    class Unconfirmed < StandardError
    end

    NOTE_FIELD = "hubspot_ticket_note_id"
    PENDING_FIELD = "hubspot_ticket_write_pending"
    TICKET_TO_CONTACT = 16
    NOTE_TO_TICKET = 228
    NOTE_BODY_LIMIT = 65_536
    # Leave time for token verification and 30-second API calls under the five-minute lock.
    REPLY_BATCH_SIZE = 4

    def self.with_lock(topic_id, &block)
      DistributedMutex.synchronize("hubspot_ticket_#{topic_id}", validity: 5.minutes, &block)
    end

    def initialize(topic, configuration)
      @topic = topic
      @configuration = configuration
      @ticket_id = topic.custom_fields[OutboundTopicsFlow::TICKET_FIELD]
    end

    def push_topic(refresh: false)
      post = @topic.first_post
      return unless post && post.post_type == Post.types[:regular] && !post.hidden?
      if @ticket_id
        refresh_ticket(post) if refresh || @topic.custom_fields[TicketStatus::FIELD].blank?
        return enqueue_replies
      end

      track(post) do
        contact = contact_id
        next :skipped_waiting_for_hubspot_contact unless contact
        next :skipped_waiting_for_email if contact == :unverified
        properties = api.ticket_stage.merge(subject: @topic.title, content: body(post))
        status = TicketStatus.snapshot(api.ticket_pipelines, properties.stringify_keys)
        create(post, "tickets", properties, contact, TICKET_TO_CONTACT) do |id|
          @topic.upsert_custom_fields(
            OutboundTopicsFlow::TICKET_FIELD => id,
            TicketStatus::FIELD => status,
          )
          @ticket_id = id
        end
        :ticket_created if @ticket_id
      end
      return unless @ticket_id
      TicketStatus.notify(@topic)
      enqueue_replies
    end

    def refresh_ticket(post, refresh_pipeline: false)
      was_missing = TicketStatus.missing?(@topic)
      track(post) do
        TicketStatus.refresh!(@topic, api:, refresh_pipeline:)
        :ticket_refreshed
      rescue TicketStatus::Missing
        raise unless was_missing
      end
    end

    def enqueue_replies
      return if !@ticket_id || TicketStatus.missing?(@topic)
      first_id = unsent_replies.pick(:id)
      enqueue_batch(first_id) if first_id
    end

    def push_replies(from_post_id, ticket_id)
      return if !@ticket_id || @ticket_id != ticket_id || TicketStatus.missing?(@topic)
      ids =
        unsent_replies.where("posts.id >= ?", from_post_id).limit(REPLY_BATCH_SIZE + 1).pluck(:id)
      ids
        .first(REPLY_BATCH_SIZE)
        .each do |id|
          push_reply(id)
        rescue RateLimited => error
          return enqueue_batch(id, delay: error.retry_after)
        rescue Unconfirmed
          next
        rescue InvalidApiResponse => error
          raise if [400, 409, 422].exclude?(error.status)
        end
      enqueue_batch(ids.last) if ids.size > REPLY_BATCH_SIZE
    end

    def push_reply(post_id)
      return if !@ticket_id || TicketStatus.missing?(@topic)
      post = replies.find_by(id: post_id)
      return if !post || post.custom_fields[NOTE_FIELD]
      track(post) do
        properties = { hs_timestamp: post.created_at.iso8601(3), hs_note_body: note_body(post) }
        create(post, "notes", properties, @ticket_id, NOTE_TO_TICKET) do |id|
          post.upsert_custom_fields(NOTE_FIELD => id)
        end
        :note_created if post.custom_fields[NOTE_FIELD]
      end
    end

    private

    def enqueue_batch(first_id, delay: nil)
      args = {
        topic_id: @topic.id,
        ticket_id: @ticket_id,
        configuration_id: @configuration.id,
        from_post_id: first_id,
      }
      if delay
        Jobs.enqueue_in(delay, OutboundTopicsFlow.reply_job, args)
      else
        Jobs.enqueue(OutboundTopicsFlow.reply_job, args)
      end
    end

    def unsent_replies
      sent = PostCustomField.where(name: NOTE_FIELD).where("post_custom_fields.post_id = posts.id")
      replies.where.not(sent.arel.exists).order(:id)
    end

    def replies
      Post
        .where(topic_id: @topic.id, post_type: Post.types[:regular], hidden: false)
        .where.not(post_number: 1)
    end

    def body(post)
      author = post.user ? "@#{post.user.username}" : I18n.t("hubspot.unknown_author")
      "#{author}\n#{post.full_url}\n\n#{post.raw.truncate(30_000)}"
    end

    def note_body(post)
      html = ERB::Util.html_escape(body(post)).gsub("\n", "<br>")
      return html if html.length <= NOTE_BODY_LIMIT

      # Only escaped entities and generated line breaks can start with & or <.
      html.first(NOTE_BODY_LIMIT - 3).sub(/[&<][^;>]*\z/, "") + "..."
    end

    def api
      @api ||= Api.new
      unless @api.account == @configuration.account
        raise Discourse::InvalidParameters.new(:hubspot_portal_id)
      end
      @api
    end

    def contact_id
      user = @topic.user
      return unless user
      DistributedMutex.synchronize("hubspot_person_create_#{user.id}", validity: 5.minutes) do
        link = ContactLink.new(@configuration.account, user.id)
        id = link.linked_id
        if id
          return id if Array(api.scopes).exclude?("crm.objects.contacts.read")
          record = api.get("objects/contacts/#{ERB::Util.url_encode(id)}", allow_not_found: true)
          return active_contact_id(record) if record
        end
        unless @configuration.create_contact? &&
                 DiscourseCrm::UserEligibility.auto_create_eligible?(user)
          raise MissingContact if id
          return
        end
        return :unverified unless DiscourseCrm::UserEligibility.email_verified?(user)
        return unless can_create_contact?
        record =
          api.get(
            "objects/contacts/#{ERB::Util.url_encode(user.email)}",
            idProperty: "email",
            allow_not_found: true,
          )
        unless record
          raise MissingContact if id && !api.archived_contact?(id)
          return unless can_create_contact?
          record = api.post("objects/contacts", properties: { email: user.email })
        end
        replacement_id = active_contact_id(record)
        link.save!(replacement_id, except_topic_id: @topic.id)
        replacement_id
      end
    end

    def active_contact_id(record)
      Api.active_record_id(record) || raise(InvalidApiResponse.new("Invalid HubSpot contact"))
    end

    def can_create_contact?
      OutboundTopicsFlow.current_owner?(@topic.id, @configuration, create_contact: true)
    end

    def ready_to_send?(post)
      OutboundTopicsFlow.current_owner?(@topic.id, @configuration) do |topic|
        next false if topic.custom_fields[OutboundTopicsFlow::TICKET_FIELD] != @ticket_id
        next false if TicketStatus.missing?(topic)
        next false if !@ticket_id && topic.user_id != @topic.user_id
        next false if PostCustomField.exists?(post_id: post.id, name: [NOTE_FIELD, PENDING_FIELD])
        Post.exists?(
          id: post.id,
          topic_id: topic.id,
          post_type: Post.types[:regular],
          hidden: false,
        )
      end
    end

    def create(post, object, properties, target, type)
      client = api
      association = {
        to: {
          id: target,
        },
        types: [{ associationCategory: "HUBSPOT_DEFINED", associationTypeId: type }],
      }
      # Persist before POST so a worker crash cannot cause a duplicate on retry.
      PostCustomField.transaction do
        return unless ready_to_send?(post)
        post.upsert_custom_fields(PENDING_FIELD => @configuration.account)
      end
      begin
        response = client.post("objects/#{object}", properties:, associations: [association])
        id = Api.active_record_id(response)
        raise Unconfirmed unless id
      rescue InvalidApiResponse => error
        raise Unconfirmed unless (400..499).cover?(error.status) && error.status != 408
        clear_pending(post)
        raise
      rescue InvalidCredentials
        clear_pending(post)
        raise
      rescue Faraday::Error, JSON::ParserError
        raise Unconfirmed
      end
      PostCustomField.transaction do
        yield id
        clear_pending(post)
      end
    end

    def clear_pending(post)
      PostCustomField.where(post_id: post.id, name: PENDING_FIELD).delete_all
    end

    def track(post)
      if post.custom_fields[PENDING_FIELD]
        marker = PostCustomField.find_by!(post_id: post.id, name: PENDING_FIELD)
        if DiscourseCrm::SyncAttempt.exists?(
             configuration_id: @configuration.id,
             post_id: post.id,
             error_class: Unconfirmed.name,
             created_at: marker.created_at..,
           )
          return
        end
        raise Unconfirmed
      end
      reason = yield
      return unless reason
      if reason.to_s.start_with?("skipped_")
        attempts =
          DiscourseCrm::SyncAttempt.where(configuration_id: @configuration.id, post_id: post.id)
        return if attempts.order(id: :desc).pick(:reason) == reason.to_s
      else
        @configuration.update_column(:last_synced_at, Time.current)
      end
      DiscourseCrm::SyncAttempt.record(@configuration, nil, reason: reason.to_s, post_id: post.id)
    rescue => error
      DiscourseCrm::SyncAttempt.record(@configuration, nil, error:, post_id: post.id)
      raise
    end
  end
end
