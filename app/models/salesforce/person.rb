# frozen_string_literal: true

module ::Salesforce
  class AmbiguousEmailMatch < StandardError
    attr_reader :object_name

    def initialize(object_name)
      @object_name = object_name
      super(I18n.t("salesforce.error.ambiguous_email_match", object_name: object_name))
    end
  end

  class Person
    OBJECT_NAME = ""
    ID_FIELD = ""
    FIELD_NAME_PATTERN = /\A[A-Za-z][A-Za-z0-9_]*\z/

    def self.for_object(object_name)
      case object_name
      when Lead::OBJECT_NAME
        Lead
      when Contact::OBJECT_NAME
        Contact
      else
        raise Discourse::InvalidParameters.new(:object)
      end
    end

    def self.link!(user, id, created:, account: nil, **details)
      if account
        DiscourseCrm::RecordLink.link!(
          provider: "salesforce",
          account:,
          object: self::OBJECT_NAME,
          user_id: user.id,
          external_id: id,
        )
      end
      # The user object can be stale when another job linked the user first.
      previous_id = UserCustomField.where(user_id: user.id, name: self::ID_FIELD).pick(:value)
      user.custom_fields[self::ID_FIELD] = id
      user.save_custom_fields
      announce_link(user, id, previous_id, created:, **details)
    end

    def self.announce_link(user, id, previous_id, created:, acting_user: nil, source_topic_id: nil)
      return if id.blank? || id == previous_id

      context = source_topic_id ? { source_topic_id: } : {}
      DiscourseEvent.trigger(
        :salesforce_person_linked,
        user,
        self::OBJECT_NAME,
        id,
        created: created,
        email_verified: DiscourseCrm::UserEligibility.email_verified?(user),
        acting_user:,
        **context,
      )
    end

    def self.create!(
      user,
      acting_user: nil,
      check_access: nil,
      require_verified_email: false,
      account: nil,
      source_topic_id: nil
    )
      DistributedMutex.synchronize(
        "salesforce_person_create_#{user.id}",
        validity: ConfiguredUserSync::SYNC_LOCK_VALIDITY,
      ) do
        user.reload
        return if user.custom_fields[self::ID_FIELD].present?
        return if require_verified_email && !DiscourseCrm::UserEligibility.email_verified?(user)

        if sync(
             user,
             acting_user:,
             require_unique: block_given?,
             account:,
             source_topic_id:,
             &check_access
           )
          group.add(user)
          return user.custom_fields[self::ID_FIELD]
        end

        id = yield if block_given?
        unless id
          api = Salesforce.api
          check_access&.call
          id = api.post("sobjects/#{self::OBJECT_NAME}", payload(user)).fetch("id")
          link!(user, id, created: true, acting_user:, account:, source_topic_id:)
        end
        group.add(user)

        id
      end
    end

    def self.sync(user, acting_user: nil, require_unique: false, account: nil, source_topic_id: nil)
      mode = DiscourseCrm::UserEligibility.email_verified?(user) ? sync_mode : "link_only"
      sync_payload =
        if mode == "link_only"
          {}
        else
          payload(user).slice(*fields_to_sync)
        end

      api = Salesforce.api
      yield if block_given?
      record =
        find_by_email(
          user.email,
          api:,
          fields: sync_payload.keys,
          require_unique: require_unique || sync_payload.present?,
        )
      return false if record.blank?

      yield if block_given?
      link!(user, record["Id"], created: false, acting_user:, account:, source_topic_id:)

      return true if sync_payload.empty?

      fields =
        sync_payload.each_with_object({}) do |(field, value), result|
          existing_value = record[field.to_s]
          next if value.nil? || (value.respond_to?(:empty?) && value.empty?)
          if mode == "fill_blank"
            next if existing_value.present? || existing_value == false
          end

          result[field] = value
        end

      fields =
        DiscoursePluginRegistry.apply_modifier(
          :salesforce_person_sync_fields,
          fields,
          sync_payload,
          record,
        )
      return true if fields.empty?

      yield if block_given?
      update!(record["Id"], fields, api:)
      true
    end

    def self.sync_mode
      "link_only"
    end

    def self.fields_to_sync
      []
    end

    def self.find_by_email(email, fields: [], require_unique: false, api: Salesforce.api)
      # Keep the default lookup ID-only because create/link callers do not need record data.
      fields = ["Id", *fields.map(&:to_s)].uniq
      invalid_field = fields.find { |field| !FIELD_NAME_PATTERN.match?(field) }
      raise ArgumentError, "Invalid Salesforce field name: #{invalid_field}" if invalid_field

      escaped_email = escape_soql_string(email)
      conditions = ["Email = '#{escaped_email}'"]
      conditions << "IsConverted = false" if self == Lead
      result =
        api.query(
          "SELECT #{fields.join(",")} FROM #{self::OBJECT_NAME} WHERE #{conditions.join(" AND ")}",
        )
      return if result["totalSize"] == 0
      raise AmbiguousEmailMatch.new(self::OBJECT_NAME) if require_unique && result["totalSize"] > 1

      result["records"][0]
    end

    def self.find_id_by_email(email)
      find_by_email(email)&.dig("Id")
    end

    def self.update!(id, fields, api: Salesforce.api)
      api.patch("sobjects/#{self::OBJECT_NAME}/#{id}", fields)
    end

    def self.group
      not_implemented
    end

    def self.payload(user)
      not_implemented
    end

    def self.escape_soql_string(value)
      value.to_s.gsub(/['\\]/) { |character| "\\#{character}" }
    end

    private

    def self.not_implemented
      raise "Not implemented."
    end
  end
end
