# frozen_string_literal: true

module DiscourseCrm
  class CardTemplate::ListSamples
    include Service::Base

    SAMPLE_LIMIT = 5

    params do
      attribute :configuration_id, :integer

      validates :configuration_id, presence: true
    end

    policy :can_manage
    model :configuration
    model :users, optional: true
    model :samples, :build_samples

    private

    def can_manage(guardian:)
      guardian.can_manage_crm_card_templates?
    end

    def fetch_configuration(params:)
      DiscourseCrm::SyncConfiguration.active.user_pulls.find_by(id: params.configuration_id)
    end

    def fetch_users(configuration:)
      DiscourseCrm::UserEligibility
        .pull_eligible_users
        .where(id: configuration.record_links.select(:user_id))
        .order(:id)
        .limit(SAMPLE_LIMIT)
    end

    def build_samples(configuration:, users:)
      card = DiscourseCrm::Card.new(configuration)
      records =
        configuration
          .record_links
          .where(user_id: users.map(&:id))
          .includes(record: :company)
          .order(:id)
          .group_by(&:user_id)
          .transform_values { |links| links.filter_map(&:record).first }
      samples =
        users.filter_map do |user|
          record = records[user.id]
          DiscourseCrm::CardSample.new(card, user:, record:) if record
        end
      samples.presence || [DiscourseCrm::CardSample.new(card)]
    end
  end
end
