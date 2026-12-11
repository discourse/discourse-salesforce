# frozen_string_literal: true

module DiscourseCrm
  class PermissionError < StandardError
    attr_reader :guidance, :requirements, :settings_link

    def initialize(message, guidance:, requirements: [], settings_link: nil)
      super(message)
      @guidance = guidance
      @requirements = requirements
      @settings_link = settings_link
    end
  end
end
