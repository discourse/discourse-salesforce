# frozen_string_literal: true

module ::Salesforce
  class FeedItem
    ID_FIELD = "salesforce_feed_item_id"

    attr_reader :parent_id, :post, :max_feed_items

    def initialize(uid, post)
      @parent_id = uid
      @post = post
      @max_feed_items = SiteSetting.salesforce_max_feed_items_per_day
    end

    def create!
      return if post.post_type != Post.types[:regular]
      return if self.class == ::Salesforce::FeedItem && post.topic.private_message?

      limiter = RateLimiter.new(nil, "#{self.class::ID_FIELD}_#{parent_id}", max_feed_items, 1.day)
      if has_rate_limit? && (max_feed_items.zero? || !limiter.can_perform?)
        return :skipped_rate_limit
      end

      api = Api.new
      return if self.class == FeedItem && Associations.foreign_person_link?(post.user_id, parent_id)
      save_remote_record(api)
      limiter.performed! if has_rate_limit?

      :created
    end

    def save_remote_record(api)
      id = api.create_record(self.class.name.demodulize, payload)
      post.upsert_custom_fields(self.class::ID_FIELD => id)
    end

    def payload
      {
        Body: PostContent.body_for(post, max_length: 9_500),
        LinkUrl: post.full_url,
        Title: post.topic.title,
        Type: "LinkPost",
        Visibility: SiteSetting.salesforce_feed_item_visibility,
        ParentId: parent_id,
      }
    end

    def has_rate_limit?
      max_feed_items > -1 && post.post_number > 1
    end
  end
end
