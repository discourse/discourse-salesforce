# frozen_string_literal: true

module DiscourseCrm
  class PermissionError < StandardError
    attr_reader :guidance, :requirements

    def initialize(message, guidance:, requirements: [])
      super(message)
      @guidance = guidance
      @requirements = requirements
    end
  end
end
