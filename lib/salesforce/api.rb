# frozen_string_literal: true

require "json"
require "cgi"
require "digest"

module ::Salesforce
  class Api
    VERSION = "49.0"
    REQUEST_TIMEOUT = 30
    OPEN_TIMEOUT = 10
    WRITABLE_FIELDS_CACHE_TTL = 2.hours
    # Compound and binary fields cannot be stored as a single value.
    UNREADABLE_FIELD_TYPES = %w[address location base64].freeze
    INVALID_RESPONSE = "salesforce.error.invalid_response"
    ACCESS_TOKEN_KEY = "salesforce_access_token"
    CREDENTIAL_SETTINGS = %i[
      salesforce_authorization_server_url
      salesforce_consumer_key
      salesforce_server_key_contents
      salesforce_username
    ].freeze

    attr_reader :faraday, :prefix

    def initialize
      set_access_token

      @describe_cache_prefix = self.class.describe_cache_prefix
      @session_token = access_token
      @faraday =
        Faraday.new(
          url: SiteSetting.salesforce_instance_url,
          headers: {
            "Authorization" => "Bearer #{@session_token}",
          },
        ) do |connection|
          connection.options.timeout = REQUEST_TIMEOUT
          connection.options.open_timeout = OPEN_TIMEOUT
        end
      @prefix = "/services/data/v#{VERSION}"
    end

    def describe(object, refresh: false)
      if %w[Lead Contact Case CaseComment Account Opportunity].exclude?(object)
        raise Discourse::InvalidParameters.new(:object)
      end
      Rails
        .cache
        .fetch(
          "#{@describe_cache_prefix}:#{object}",
          expires_in: WRITABLE_FIELDS_CACHE_TTL,
          force: refresh,
        ) do
          metadata = get("sobjects/#{object}/describe")
          unless metadata.is_a?(Hash) && metadata["fields"].is_a?(Array) &&
                   metadata["fields"].all? { |field| field.is_a?(Hash) }
            raise InvalidApiResponse, "Invalid Salesforce object description"
          end
          fields =
            metadata
              .fetch("fields")
              .map do |field|
                field.slice(
                  "name",
                  "label",
                  "type",
                  "custom",
                  "createable",
                  "updateable",
                  "filterable",
                  "calculated",
                  "autoNumber",
                )
              end
          cache_case_picklist(metadata["fields"]) if object == "Case"
          metadata.slice("queryable", "createable", "updateable").merge("fields" => fields)
        end
    end

    def self.writable_fields(metadata)
      metadata
        .fetch("fields")
        .filter_map do |field|
          next unless field["createable"] || field["updateable"]
          next if field["calculated"] || field["autoNumber"]
          field.except("calculated", "autoNumber", "filterable")
        end
    end

    def self.readable_fields(metadata)
      metadata
        .fetch("fields")
        .filter_map do |field|
          next if UNREADABLE_FIELD_TYPES.include?(field["type"])
          field.slice("name", "label", "type", "custom")
        end
    end

    # `include_deleted` also returns records in the recycle bin, with IsDeleted set.
    def query(soql, include_deleted: false)
      get("#{include_deleted ? "queryAll" : "query"}/?q=#{CGI.escape(soql)}")
    end

    # Every record a query matches, following Salesforce's continuation links.
    def query_all(soql)
      result = query(soql)
      records = result.fetch("records")
      while result["nextRecordsUrl"]
        path = result.fetch("nextRecordsUrl")
        unless path.start_with?("#{prefix}/query/")
          raise InvalidApiResponse.new("Invalid query continuation")
        end
        result = get(path.delete_prefix("#{prefix}/"))
        records.concat(result.fetch("records"))
      end
      records
    end

    def convert_lead(id, status)
      # The partner SOAP API uses the OAuth access token as its session ID.
      body = <<~XML
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" xmlns:p="urn:partner.soap.sforce.com">
          <s:Header><p:SessionHeader><p:sessionId>#{CGI.escapeHTML(@session_token)}</p:sessionId></p:SessionHeader></s:Header>
          <s:Body><p:convertLead><p:leadConverts>
            <p:convertedStatus>#{CGI.escapeHTML(status)}</p:convertedStatus>
            <p:doNotCreateOpportunity>true</p:doNotCreateOpportunity>
            <p:leadId>#{CGI.escapeHTML(id)}</p:leadId>
          </p:leadConverts></p:convertLead></s:Body>
        </s:Envelope>
      XML
      response =
        faraday.post(
          "/services/Soap/u/#{VERSION}",
          body,
          "Content-Type" => "text/xml; charset=utf-8",
          "SOAPAction" => '""',
        )
      doc = Nokogiri.XML(response.body) { |options| options.strict.nonet }
      ns = {
        "p" => "urn:partner.soap.sforce.com",
        "s" => "http://schemas.xmlsoap.org/soap/envelope/",
      }
      result = doc.at_xpath("/s:Envelope/s:Body/p:convertLeadResponse/p:result", ns)
      contact_id = result&.at_xpath("p:contactId", ns)&.text
      success = result&.at_xpath("p:success", ns)&.text
      if response.success? && success != "false"
        unless success == "true" &&
                 Associations.matching_id?(result.at_xpath("p:leadId", ns)&.text, id) &&
                 Associations::ID_PATTERN.match?(contact_id.to_s) && contact_id.start_with?("003")
          raise InvalidApiResponse, "Invalid Salesforce Lead conversion response"
        end
        return contact_id
      end
      code =
        result&.at_xpath("p:errors/p:statusCode", ns)&.text ||
          doc.at_xpath("/s:Envelope/s:Body/s:Fault/faultcode", ns)&.text&.split(":")&.last
      raise InvalidApiResponse.new(
              [{ errorCode: code.presence || "LEAD_CONVERSION_FAILED" }].to_json,
              status: response.status,
            )
    rescue Nokogiri::XML::SyntaxError
      raise InvalidApiResponse, "Invalid Salesforce Lead conversion response"
    end

    def get(path)
      call(path) { |uri| faraday.get(uri) }
    end

    def post(path, fields)
      call(path) { |uri| faraday.post(uri, fields.to_json, "Content-Type": "application/json") }
    end

    def create_record(object, fields)
      result = post("sobjects/#{object}", fields)
      id = result["id"] if result.is_a?(Hash)
      unless id.is_a?(String) && id.present? && result["success"] != false
        raise InvalidApiResponse, "Salesforce did not confirm creation of #{object}"
      end
      id
    end

    def patch(path, fields)
      call(path) { |uri| faraday.patch(uri, fields.to_json, "Content-Type": "application/json") }
    end

    def call(path)
      uri = File.join(prefix, path)
      response = yield(uri)

      case response.status
      when 200, 201
        JSON.parse(response.body.to_s)
      when 204
        nil
      else
        e =
          ::Salesforce::InvalidApiResponse.new(
            response.body.presence || "",
            status: response.status,
          )
        e.set_backtrace(caller)
        DiscourseCrm::ConnectionError.log(e, operation: "api")
        raise e
      end
    end

    def self.cached_writable_fields(object, refresh: false)
      new.cached_writable_fields(object, refresh: refresh)
    end

    def cached_writable_fields(object, refresh: false)
      self.class.writable_fields(describe(object, refresh:))
    end

    def self.cached_readable_fields(object, refresh: false)
      new.cached_readable_fields(object, refresh: refresh)
    end

    def cached_readable_fields(object, refresh: false)
      self.class.readable_fields(describe(object, refresh:))
    end

    def cache_case_picklist(fields)
      status = fields.find { |field| field["name"] == "Status" }
      stages =
        Array(status&.dig("picklistValues")).filter_map do |entry|
          next unless entry.is_a?(Hash) && entry["active"] == true
          value = entry["value"]
          next unless value.is_a?(String) && value.present?

          label = entry["label"]
          { id: value, label: label.is_a?(String) && label.present? ? label : value }
        end
      # Keep the last known order between syncs without calling Salesforce on topic views.
      Rails.cache.write("#{@describe_cache_prefix}:CaseStatus", stages, expires_in: 30.days)
    end
    private :cache_case_picklist

    def self.cached_case_stages
      Rails.cache.read("#{describe_cache_prefix}:CaseStatus")
    end

    def cache_case_stages
      key = "#{@describe_cache_prefix}:CaseStatus"
      return if Rails.cache.exist?("#{key}:failed")

      describe("Case", refresh: !Rails.cache.exist?(key))
    rescue InvalidApiResponse, InvalidCredentials, Faraday::Error, JSON::ParserError
      # Keep syncing cases without retrying a failed picklist request for every case.
      Rails.cache.write("#{key}:failed", true, expires_in: 5.minutes)
    end

    def self.describe_cache_prefix
      connection = [
        RailsMultisite::ConnectionManagement.current_db,
        SiteSetting.salesforce_authorization_server_url,
        SiteSetting.salesforce_consumer_key,
        SiteSetting.salesforce_username,
        SiteSetting.salesforce_instance_url,
      ].join(":")
      "salesforce:describe:v1:#{Digest::SHA256.hexdigest(connection)}"
    end

    def set_access_token
      if !self.class.has_credentials?
        ProblemCheckTracker[:salesforce_invalid_credentials].problem!
        raise Salesforce::InvalidCredentials
      end

      ProblemCheckTracker[:salesforce_app_not_approved].no_problem!

      return if access_token.present? && SiteSetting.salesforce_instance_url.present?

      connection =
        Faraday.new(url: SiteSetting.salesforce_authorization_server_url) do |faraday|
          faraday.options.timeout = REQUEST_TIMEOUT
          faraday.options.open_timeout = OPEN_TIMEOUT
        end
      response =
        connection.post("/services/oauth2/token") do |req|
          req.headers["Content-Type"] = "application/x-www-form-urlencoded"
          req.body =
            URI.encode_www_form(
              {
                grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
                assertion: jwt_assertion,
              },
            )
        end

      status = response.status
      body = response.body

      if status == 400 && body.include?("user hasn't approved this consumer")
        ProblemCheckTracker[:salesforce_app_not_approved].problem!
      end
      if status >= 300 && SiteSetting.salesforce_api_error_logs
        Rails.logger.error("Salesforce authentication request failed: status=#{status}")
      end

      if status == 429 || status >= 500
        raise Salesforce::InvalidApiResponse.new(
                "Authentication service unavailable",
                status: status,
              )
      end
      if status != 200
        ProblemCheckTracker[:salesforce_invalid_credentials].problem!
        raise Salesforce::InvalidCredentials
      end

      ProblemCheckTracker[:salesforce_invalid_credentials].no_problem!
      data = JSON.parse(body)
      token = data.fetch("access_token")
      user_id = data["id"].to_s[%r{/id/[^/]+/(005[A-Za-z0-9]{12}(?:[A-Za-z0-9]{3})?)\z}, 1]
      Discourse.redis.setex(identity_cache_key(token), 10.minutes, user_id.to_s)
      Discourse.redis.setex(ACCESS_TOKEN_KEY, 10.minutes, token)
      SiteSetting.salesforce_instance_url = data["instance_url"]
    end

    def integration_user_id
      Discourse.redis.get(identity_cache_key(@session_token)).presence
    end

    def identity_cache_key(token)
      "salesforce:integration_user:#{Digest::SHA256.hexdigest(token)}"
    end
    private :identity_cache_key

    def access_token
      Discourse.redis.get(ACCESS_TOKEN_KEY)
    end

    def claims
      {
        iss: SiteSetting.salesforce_consumer_key,
        sub: SiteSetting.salesforce_username,
        aud: SiteSetting.salesforce_authorization_server_url,
        iat: Time.now.utc.to_i,
        exp: Time.now.utc.to_i + 180,
      }
    end

    def private_key
      OpenSSL::PKey::RSA.new(SiteSetting.salesforce_server_key_contents)
    rescue OpenSSL::PKey::PKeyError
      raise Salesforce::InvalidCredentials
    end

    def jwt_assertion
      JWT.encode(claims, private_key, "RS256")
    end

    def self.has_credentials?
      SiteSetting.salesforce_consumer_key.present? && SiteSetting.salesforce_username.present? &&
        SiteSetting.salesforce_server_key_contents.present? &&
        SiteSetting.salesforce_authorization_server_url.present?
    end

    def self.reset_access_token_cache!
      Discourse.redis.del(ACCESS_TOKEN_KEY)
    end
  end
end
