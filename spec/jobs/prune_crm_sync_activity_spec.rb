# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe Jobs::PruneCrmSyncActivity do
  fab!(:configuration, :sync_configuration)

  it "keeps only the current unconfirmed write until it is resolved" do
    post = Fabricate(:post)
    error = Salesforce::CaseDelivery::Unconfirmed.new
    previous = DiscourseCrm::SyncAttempt.record(configuration, nil, post_id: post.id, error:)
    previous.update!(created_at: 1.day.ago)
    post.upsert_custom_fields(Salesforce::CaseDelivery::PENDING_FIELD => "true")
    pending = DiscourseCrm::SyncAttempt.record(configuration, nil, post_id: post.id, error:)
    freeze_time(91.days.from_now)

    described_class.new.execute({})
    expect(DiscourseCrm::SyncAttempt.pluck(:id)).to eq([pending.id])

    Salesforce::CaseDelivery.clear_pending(post)
    described_class.new.execute({})
    expect(DiscourseCrm::SyncAttempt.exists?(pending.id)).to be(false)
  end

  it "prunes attempts older than 90 days by default and supports unlimited retention" do
    freeze_time
    expired = DiscourseCrm::SyncAttempt.record(configuration, nil)
    expired.update!(created_at: 91.days.ago)
    boundary = DiscourseCrm::SyncAttempt.record(configuration, nil)
    boundary.update!(created_at: 90.days.ago)
    SiteSetting.crm_sync_activity_retention_days = 0
    described_class.new.execute({})
    expect(DiscourseCrm::SyncAttempt.count).to eq(2)

    SiteSetting.remove_override!(:crm_sync_activity_retention_days)
    described_class.new.execute({})
    expect(DiscourseCrm::SyncAttempt.pluck(:id)).to eq([boundary.id])
  end
end
