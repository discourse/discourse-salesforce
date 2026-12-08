# frozen_string_literal: true

module ::Salesforce
  class InvalidApiResponse < ::StandardError
    OBJECT_ACCESS_CODES = %w[
      INVALID_TYPE
      INSUFFICIENT_ACCESS
      INSUFFICIENT_ACCESS_OR_READONLY
    ].freeze

    attr_reader :status

    def sync_activity_diagnostics
      body = JSON.parse(message)
      items = body.is_a?(Array) ? body : [body]
      codes =
        items.filter_map do |item|
          next unless item.is_a?(Hash)
          code = item["errorCode"] || item["statusCode"]
          code if code.is_a?(String) && code.match?(/\A[A-Z][A-Z0-9_]{0,99}\z/)
        end
      { codes: codes.uniq.first(20) }
    rescue JSON::ParserError
      {}
    end

    def object_unavailable?
      return true if status == 404
      return false if [400, 403].exclude?(status)
      codes = Array(sync_activity_diagnostics[:codes])
      if status == 403
        return false unless forbidden_category(codes) == "permissions"
        return true if codes.empty?
      end
      codes.intersect?(OBJECT_ACCESS_CODES)
    end

    def forbidden_category(codes = Array(sync_activity_diagnostics[:codes]))
      return "rate_limit" if codes.include?("REQUEST_LIMIT_EXCEEDED")
      return "api_disabled" if codes.include?("API_DISABLED_FOR_ORG")
      "permissions"
    end

    def initialize(message = nil, status: nil)
      super(message)
      @status = status
    end
  end
end
