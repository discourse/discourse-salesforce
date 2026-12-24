# frozen_string_literal: true

module DiscourseCrm
  class CardSample
    EXAMPLE_ID = "example"

    attr_reader :user, :values, :detail_values

    def initialize(card, user: nil, record: nil)
      @user = user
      @values = card.values(record)
      @detail_values = card.detail_values(record)
    end
  end
end
