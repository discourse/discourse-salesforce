# frozen_string_literal: true

module DiscourseCrm
  class Card::ShowDetails
    include Service::Base

    params do
      attribute :post_id, :integer

      validates :post_id, presence: true
    end

    model :post
    policy :can_see_post
    model :details

    private

    def fetch_post(params:)
      Post.find_by(id: params.post_id)
    end

    def can_see_post(guardian:, post:)
      guardian.can_see?(post)
    end

    def fetch_details(guardian:, post:)
      DiscourseCrm::Card.details_for(post.user_id, guardian:)
    end
  end
end
