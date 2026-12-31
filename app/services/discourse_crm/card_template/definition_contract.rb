# frozen_string_literal: true

module DiscourseCrm
  class CardTemplate::DefinitionContract < CardTemplate::LayoutContract
    attribute :name, :string
    attribute :group_ids, :array, default: []

    validates :name,
              presence: true,
              length: {
                maximum: DiscourseCrm::CardTemplate::MAX_NAME_LENGTH,
              }
    validate :group_ids_are_group_ids

    def group_ids_are_group_ids
      return if group_ids.is_a?(Array) && group_ids.all?(Integer)
      errors.add(:group_ids, :invalid)
    end

    def definition
      { name: name.strip, group_ids:, **layout }
    end
  end
end
