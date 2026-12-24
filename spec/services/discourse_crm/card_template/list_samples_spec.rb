# frozen_string_literal: true

require_relative "../../../spec_helper"

RSpec.describe DiscourseCrm::CardTemplate::ListSamples do
  include_context "with hubspot spec helper"

  describe described_class::Contract, type: :model do
    it { is_expected.to validate_presence_of(:configuration_id) }
  end

  describe ".call" do
    subject(:result) { described_class.call(params:, **dependencies) }

    fab!(:admin)
    fab!(:lead_user, :verified_user)
    fab!(:customer_user, :verified_user)
    fab!(:unlinked_user, :verified_user)

    let!(:configuration) { Fabricate(:hubspot_card_pull) }
    let(:params) { { configuration_id: configuration.id } }
    let(:dependencies) { { guardian: admin.guardian } }
    let(:contacts) do
      [
        [lead_user, "501", { "lifecyclestage" => "lead", "jobtitle" => "Engineer" }],
        [customer_user, "502", { "lifecyclestage" => "customer", "is_champion" => "true" }],
      ]
    end

    before do
      Fabricate(:crm_record, object: "company", external_id: "acme", data: { "name" => "Acme" })
      contacts.each do |user, external_id, data|
        Fabricate(:crm_record, external_id:, company_external_id: "acme", data:)
        Fabricate(:crm_record_link, user_id: user.id, external_id:)
      end
    end

    context "when the contract is invalid" do
      let(:params) { { configuration_id: nil } }

      it { is_expected.to fail_a_contract }
    end

    context "when the current user is not an admin" do
      let(:dependencies) { { guardian: Fabricate(:moderator).guardian } }

      it { is_expected.to fail_a_policy(:can_manage) }
    end

    context "when the configuration is not an active pull" do
      let(:params) { { configuration_id: Fabricate(:sync_configuration).id } }

      it { is_expected.to fail_to_find_a_model(:configuration) }
    end

    context "when the pull has linked users" do
      it { is_expected.to run_successfully }

      it "samples the linked users with the values a card shows for each" do
        expect(
          result[:samples].map { |sample| [sample.user, sample.values, sample.detail_values] },
        ).to eq(
          [
            [
              lead_user,
              {
                "contact.lifecyclestage" => "Lead",
                "contact.jobtitle" => "Engineer",
                "company.name" => "Acme",
              },
              {
                "contact.lifecyclestage" => "Lead",
                "contact.jobtitle" => "Engineer",
                "company.name" => "Acme",
              },
            ],
            [
              customer_user,
              {
                "contact.lifecyclestage" => "Customer",
                "contact.is_champion" => "Champion",
                "company.name" => "Acme",
              },
              {
                "contact.lifecyclestage" => "Customer",
                "contact.is_champion" => "Yes",
                "company.name" => "Acme",
              },
            ],
          ],
        )
      end

      it "samples no more users than the limit" do
        stub_const(described_class, :SAMPLE_LIMIT, 1) do
          expect(result[:samples].map(&:user)).to eq([lead_user])
        end
      end
    end

    context "when a linked user is staged" do
      fab!(:staged_user) { Fabricate(:user, staged: true, active: false) }

      let(:contacts) { [[staged_user, "503", { "lifecyclestage" => "lead" }]] }

      it "samples the staged user" do
        expect(result[:samples].map(&:user)).to eq([staged_user])
      end
    end

    context "when the pull has linked no users" do
      let(:contacts) { [] }

      it { is_expected.to run_successfully }

      it "gives one example contact that shows each property's label" do
        expect(result[:samples].map { |sample| [sample.user, sample.values] }).to eq(
          [
            [
              nil,
              {
                "contact.lifecyclestage" => "Lifecycle stage",
                "contact.jobtitle" => "Job title",
                "contact.is_champion" => "Champion",
                "company.name" => "Company name",
                "company.plan_tier" => "Plan tier",
              },
            ],
          ],
        )
      end
    end
  end
end
