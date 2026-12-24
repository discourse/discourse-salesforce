# frozen_string_literal: true

require_relative "../../../spec_helper"

RSpec.describe DiscourseCrm::CardTemplate::Update do
  include_context "with hubspot spec helper"

  describe described_class::Contract, type: :model do
    it { is_expected.to validate_presence_of(:card_template_id) }
    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(60) }
    it { is_expected.to allow_values([], [1, "2"]).for(:group_ids) }
    it { is_expected.not_to allow_values(["staff"], [1, "staff"]).for(:group_ids) }
    it { is_expected.to allow_values([], ["contact.jobtitle"]).for(:tag_properties) }
    it { is_expected.not_to allow_values([1], %w[contact.jobtitle 2]).for(:tag_properties) }

    it "requires a property for every detail row" do
      contract =
        described_class.new(
          card_template_id: 1,
          name: "Enterprise card",
          details: [{ property: "contact.jobtitle" }, { label: "Role" }],
        )

      expect(contract).to be_invalid
      expect(contract.errors.full_messages).to eq(["Details[1] property can't be blank"])
    end
  end

  describe ".call" do
    subject(:result) { described_class.call(params:, **dependencies) }

    fab!(:admin)
    fab!(:old_group, :group)
    fab!(:new_group, :group)

    let!(:configuration) { Fabricate(:hubspot_card_pull) }
    let!(:card_template) do
      Fabricate(
        :crm_card_template,
        configuration:,
        badge_property: "contact.lifecyclestage",
        heading_property: "company.name",
        tag_properties: ["contact.is_champion"],
        details: [{ "property" => "contact.jobtitle", "label" => "Role" }],
        group_ids: [old_group.id],
      )
    end
    let(:params) do
      {
        card_template_id: card_template.id,
        configuration_id: -1,
        name: " Renamed card ",
        subheading_property: "contact.jobtitle",
        highlight_property: "contact.is_champion",
        details: [{ property: "company.plan_tier", label: " Plan " }],
        group_ids: [new_group.id],
      }
    end
    let(:dependencies) { { guardian: admin.guardian } }

    before { SiteSetting.crm_segments_enabled = true }

    context "when the contract is invalid" do
      let(:params) { super().merge(name: "") }

      it { is_expected.to fail_a_contract }
    end

    context "when the current user is not an admin" do
      let(:dependencies) { { guardian: Fabricate(:moderator).guardian } }

      it { is_expected.to fail_a_policy(:can_manage) }
    end

    context "when the card template does not exist" do
      let(:params) { super().merge(card_template_id: -1) }

      it { is_expected.to fail_to_find_a_model(:card_template) }
    end

    context "when the changes make the card template invalid" do
      let(:params) { super().merge(highlight_property: "contact.jobtitle") }

      it { is_expected.to fail_with_an_invalid_model(:card_template) }

      it "keeps the stored card template" do
        expect { result }.not_to change { card_template.reload.attributes }
      end
    end

    context "when everything is ok" do
      it { is_expected.to run_successfully }

      it "replaces the name, layout and groups and keeps the pull configuration" do
        result

        expect(card_template.reload).to have_attributes(
          configuration:,
          name: "Renamed card",
          badge_property: nil,
          heading_property: nil,
          subheading_property: "contact.jobtitle",
          highlight_property: "contact.is_champion",
          tag_properties: [],
          details: [{ "property" => "company.plan_tier", "label" => "Plan" }],
          group_ids: [new_group.id],
        )
      end
    end
  end
end
