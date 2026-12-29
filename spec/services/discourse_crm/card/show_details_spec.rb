# frozen_string_literal: true

require_relative "../../../spec_helper"

RSpec.describe DiscourseCrm::Card::ShowDetails do
  include_context "with hubspot spec helper"

  describe described_class::Contract, type: :model do
    it { is_expected.to validate_presence_of(:post_id) }
  end

  describe ".call" do
    subject(:result) { described_class.call(params:, **dependencies) }

    fab!(:viewers, :group)
    fab!(:viewer) { Fabricate(:user, groups: [viewers]) }
    fab!(:author, :verified_user)
    fab!(:post) { Fabricate(:post, user: author) }

    let!(:configuration) { Fabricate(:hubspot_card_pull) }
    let!(:card_template) do
      Fabricate(
        :crm_card_template,
        configuration:,
        sections: [{ "title" => "Role", "fields" => [{ "property" => "contact.jobtitle" }] }],
        group_ids: [viewers.id],
      )
    end
    let!(:segment) { Fabricate(:crm_segment, configuration:, card_template:) }
    let!(:record) { Fabricate(:crm_record, external_id: "500", data: { "jobtitle" => "CTO" }) }
    let(:params) { { post_id: post.id } }
    let(:dependencies) { { guardian: viewer.guardian } }

    before do
      Fabricate(:crm_record_link, user_id: author.id, external_id: "500")
      segment.members.create!(user: author)
    end

    context "when the contract is invalid" do
      let(:params) { { post_id: nil } }

      it { is_expected.to fail_a_contract }
    end

    context "when the post does not exist" do
      let(:params) { { post_id: -1 } }

      it { is_expected.to fail_to_find_a_model(:post) }
    end

    context "when the current user cannot see the post" do
      fab!(:post) { Fabricate(:private_message_post, user: author) }

      it { is_expected.to fail_a_policy(:can_see_post) }
    end

    context "when the current user cannot see the author's card" do
      let(:dependencies) { { guardian: Fabricate(:user).guardian } }

      it { is_expected.to fail_to_find_a_model(:details) }
    end

    context "when everything is ok" do
      it { is_expected.to run_successfully }

      it "gives the sections of the author's card" do
        expect(result[:details][:sections]).to eq(
          [{ title: "Role", fields: [{ label: "Job title", value: "CTO" }] }],
        )
      end
    end
  end
end
