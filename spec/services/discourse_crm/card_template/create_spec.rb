# frozen_string_literal: true

require_relative "../../../spec_helper"

RSpec.describe DiscourseCrm::CardTemplate::Create do
  include_context "with hubspot spec helper"

  describe described_class::Contract, type: :model do
    it { is_expected.to validate_presence_of(:configuration_id) }
    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(60) }
    it { is_expected.to allow_values([], [1, "2"]).for(:group_ids) }
    it { is_expected.not_to allow_values(["staff"], [1, "staff"]).for(:group_ids) }
    it { is_expected.to allow_values([], ["contact.jobtitle"]).for(:tag_properties) }
    it { is_expected.not_to allow_values([1], %w[contact.jobtitle 2]).for(:tag_properties) }
    it { is_expected.not_to allow_value(nil).for(:details) }
    it { is_expected.not_to allow_value(nil).for(:sections) }

    it "requires a property for every detail row" do
      contract =
        described_class.new(
          configuration_id: 1,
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
    fab!(:group)

    let!(:configuration) { Fabricate(:hubspot_card_pull) }
    let(:params) do
      {
        configuration_id: configuration.id,
        name: " Enterprise card ",
        badge_property: "contact.lifecyclestage",
        heading_property: "company.name",
        subheading_property: "",
        highlight_property: "company.plan_tier",
        tag_properties: ["contact.is_champion"],
        details: [
          { property: "contact.jobtitle", label: " Role " },
          { property: "company.plan_tier" },
        ],
        sections: [
          { title: "Account", fields: [{ property: "company.name" }] },
          {
            title: "",
            fields: [{ property: "contact.jobtitle" }, { property: "contact.is_champion" }],
          },
        ],
        group_ids: [group.id],
      }
    end
    let(:dependencies) { { guardian: admin.guardian } }

    context "when the contract is invalid" do
      let(:params) { super().merge(name: "") }

      it { is_expected.to fail_a_contract }
    end

    context "when guided sync configuration is disabled" do
      before { SiteSetting.enable_guided_sync_configuration = false }

      it { is_expected.to fail_a_policy(:can_manage) }
    end

    context "when the current user is not an admin" do
      let(:dependencies) { { guardian: Fabricate(:moderator).guardian } }

      it { is_expected.to fail_a_policy(:can_manage) }
    end

    context "when the configuration is not an active pull" do
      let(:params) { super().merge(configuration_id: Fabricate(:sync_configuration).id) }

      it { is_expected.to fail_to_find_a_model(:configuration) }
    end

    context "when the card template is invalid" do
      let(:params) { super().merge(highlight_property: "contact.city") }

      it { is_expected.to fail_with_an_invalid_model(:card_template) }

      it "does not create a card template" do
        expect { result }.not_to change { DiscourseCrm::CardTemplate.count }
      end
    end

    context "when everything is ok" do
      it { is_expected.to run_successfully }

      it "creates the card template on the pull configuration" do
        expect { result }.to change { DiscourseCrm::CardTemplate.count }.by(1)
        expect(result[:card_template]).to have_attributes(
          configuration:,
          name: "Enterprise card",
          badge_property: "contact.lifecyclestage",
          heading_property: "company.name",
          subheading_property: nil,
          highlight_property: "company.plan_tier",
          tag_properties: ["contact.is_champion"],
          details: [
            { "property" => "contact.jobtitle", "label" => "Role" },
            { "property" => "company.plan_tier", "label" => "" },
          ],
          sections: [
            { "title" => "Account", "fields" => [{ "property" => "company.name" }] },
            {
              "title" => "",
              "fields" => [
                { "property" => "contact.jobtitle" },
                { "property" => "contact.is_champion" },
              ],
            },
          ],
          group_ids: [group.id],
        )
      end
    end

    context "with a detail whose label is null" do
      let(:params) { super().merge(details: [{ property: "contact.jobtitle", label: nil }]) }

      it "creates the card template with a blank label" do
        expect(result[:card_template]).to have_attributes(
          persisted?: true,
          details: [{ "property" => "contact.jobtitle", "label" => "" }],
        )
      end
    end

    context "with only a configuration and a name" do
      let(:params) { { configuration_id: configuration.id, name: "Empty card" } }

      it "creates a card template without properties that only admins see" do
        expect(result[:card_template]).to have_attributes(
          persisted?: true,
          property_ids: [],
          group_ids: [],
        )
      end
    end
  end
end
