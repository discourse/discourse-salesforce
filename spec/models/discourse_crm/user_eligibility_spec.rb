# frozen_string_literal: true

require_relative "../../spec_helper"

RSpec.describe DiscourseCrm::UserEligibility do
  describe ".pull_eligible_users" do
    it "returns active and staged users who are not suspended, anonymous or system users" do
      SiteSetting.allow_anonymous_mode = true
      active = Fabricate(:user)
      staged = Fabricate(:user, staged: true, active: false)
      Fabricate(:user, active: false)
      Fabricate(:user, staged: true, active: false, suspended_till: 1.day.from_now)
      anonymous = Fabricate(:user, trust_level: 1)
      AnonymousUser.create!(user: anonymous, master_user: active, active: true)

      expect(described_class.pull_eligible_users).to contain_exactly(active, staged)
    end
  end

  describe ".eligible_users" do
    it "leaves staged users out" do
      active = Fabricate(:user)
      Fabricate(:user, staged: true, active: false)

      expect(described_class.eligible_users).to contain_exactly(active)
    end
  end

  describe ".email_verified?" do
    it "preserves core verification rules without queries when associations are preloaded" do
      confirmed = Fabricate(:user)
      confirmed.activate
      unconfirmed = Fabricate(:user)
      no_tokens = Fabricate(:user)
      no_tokens.email_tokens.delete_all
      sso = Fabricate(:user)
      Fabricate(:single_sign_on_record, user: sso, external_email: sso.email.upcase)
      different_email = Fabricate(:user)
      different_email.email_tokens.delete_all
      Fabricate(:email_token, user: different_email, email: "previous@example.com", confirmed: true)
      staged = Fabricate(:user, staged: true)
      ids = [confirmed, unconfirmed, no_tokens, sso, different_email, staged].map(&:id)
      expected =
        User
          .where(id: ids)
          .to_h { |user| [user.id, user.active? && !user.staged? && user.email_confirmed?] }
      users =
        User.where(id: ids).includes(:primary_email, :email_tokens, :single_sign_on_record).to_a
      verified = nil

      queries =
        track_sql_queries do
          verified = users.to_h { |user| [user.id, described_class.email_verified?(user)] }
        end

      expect(verified).to eq(expected)
      expect(verified.values_at(*ids)).to eq([true, false, true, true, false, false])
      expect(queries).to be_empty
    end
  end
end
