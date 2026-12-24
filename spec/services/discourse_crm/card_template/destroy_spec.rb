# frozen_string_literal: true

require_relative "../../../spec_helper"

RSpec.describe DiscourseCrm::CardTemplate::Destroy do
  include_context "with hubspot spec helper"

  describe described_class::Contract, type: :model do
    it { is_expected.to validate_presence_of(:card_template_id) }
  end

  describe ".call" do
    subject(:result) { described_class.call(params:, **dependencies) }

    fab!(:admin)

    let!(:configuration) { Fabricate(:hubspot_card_pull) }
    let!(:card_template) { Fabricate(:crm_card_template, configuration:) }
    let!(:segment) { Fabricate(:crm_segment, configuration:, card_template:) }
    let(:params) { { card_template_id: card_template.id } }
    let(:dependencies) { { guardian: admin.guardian } }

    before { SiteSetting.crm_segments_enabled = true }

    context "when the contract is invalid" do
      let(:params) { { card_template_id: nil } }

      it { is_expected.to fail_a_contract }
    end

    context "when the current user is not an admin" do
      let(:dependencies) { { guardian: Fabricate(:moderator).guardian } }

      it { is_expected.to fail_a_policy(:can_manage) }
    end

    context "when the card template does not exist" do
      let(:params) { { card_template_id: -1 } }

      it { is_expected.to fail_to_find_a_model(:card_template) }
    end

    context "when everything is ok" do
      it { is_expected.to run_successfully }

      it "deletes the card template and leaves its segments without a card" do
        expect { result }.to change { DiscourseCrm::CardTemplate.count }.by(-1)
        expect(segment.reload.card_template_id).to be_nil
      end
    end
  end
end
