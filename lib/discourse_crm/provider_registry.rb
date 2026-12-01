# frozen_string_literal: true

module DiscourseCrm
  module ProviderRegistry
    # Resolve names on lookup so Rails can reload provider classes.
    def self.register(key, class_name, enabled_setting:)
      @providers ||= {}
      if @providers.key?(key) && @providers[key] != class_name
        raise ArgumentError, "CRM provider already registered: #{key}"
      end
      @providers[key] = class_name
      @enabled_settings ||= {}
      @enabled_settings[key] = enabled_setting
    end

    def self.any_enabled_except?(primary_key)
      @enabled_settings.any? do |key, setting|
        key != primary_key && SiteSetting.public_send(setting)
      end
    end

    def self.definitions
      @providers.transform_values(&:constantize)
    end
  end
end
