# frozen_string_literal: true

# name: discourse-salesforce
# about: Allows synchronization between Discourse Users and Salesforce leads/contacts, and enables Salesforce Social Login.
# meta_topic_id: 218267
# version: 0.1.0
# author: Vinoth Kannan
# url: https://github.com/discourse/discourse-salesforce
# required_version: 2.7.0

require "auth/managed_authenticator"
require "omniauth-oauth2"
require "openssl"
require "base64"

enabled_site_setting :salesforce_enabled

require_relative "lib/discourse_crm/provider_registry"

DiscourseCrm::ProviderRegistry.register(
  "salesforce",
  "Salesforce::SyncProvider",
  enabled_setting: :salesforce_enabled,
)
DiscourseCrm::ProviderRegistry.register(
  "hubspot",
  "Hubspot::SyncProvider",
  enabled_setting: :hubspot_enabled,
)

def self.enabled?
  super || DiscourseCrm::ProviderRegistry.any_enabled_except?("salesforce")
end

module ::Salesforce
  PLUGIN_NAME = "discourse-salesforce"
end

require_relative "lib/salesforce/engine"

register_asset "stylesheets/salesforce.scss"
register_asset "stylesheets/common/crm-contact-info.scss"
register_asset "stylesheets/common/crm-card-templates.scss", :admin
register_asset "stylesheets/common/crm-sync-activity.scss", :admin
register_asset "stylesheets/common/salesforce-sync-configuration.scss", :admin

add_admin_route "salesforce.title", "discourse-salesforce", use_new_show_route: true

register_svg_icon "fab-salesforce"
register_svg_icon "fab-hubspot"
register_svg_icon "address-card"
register_svg_icon "link-slash"
register_svg_icon "arrow-right-arrow-left"

after_initialize do
  if respond_to?(:register_discourse_workflows_node)
    register_discourse_workflows_node do
      [
        DiscourseWorkflows::Nodes::SalesforceCaseCreated::V1,
        DiscourseWorkflows::Nodes::SalesforcePersonLinked::V1,
        DiscourseWorkflows::Nodes::SalesforceRecord::V1,
        DiscourseWorkflows::Nodes::CrmRecords::V1,
      ]
    end
  end

  add_to_class(:guardian, :can_sync_salesforce_cases?) do
    is_admin? || (is_moderator? && SiteSetting.salesforce_allow_moderators_to_create_cases)
  end

  add_to_class(:guardian, :can_unlink_salesforce_cases?) do
    groups = SiteSetting.salesforce_case_unlink_allowed_groups.split("|")
    authenticated? &&
      ((is_admin? && groups.include?("admins")) || (is_moderator? && groups.include?("moderators")))
  end

  add_to_class(:guardian, :can_unlink_salesforce_contacts?) do
    groups = SiteSetting.salesforce_contact_unlink_allowed_groups.split("|")
    authenticated? &&
      ((is_admin? && groups.include?("admins")) || (is_moderator? && groups.include?("moderators")))
  end

  add_to_serializer(:topic_view, :can_unlink_salesforce_case) do
    SiteSetting.salesforce_enabled && scope.can_unlink_salesforce_cases?
  end

  SeedFu.fixture_paths << Rails.root.join("plugins", "discourse-salesforce", "db", "fixtures").to_s
  register_problem_check Salesforce::ProblemCheck::SalesforceInvalidCredentials
  register_problem_check Salesforce::ProblemCheck::SalesforceAppNotApproved

  allow_staff_user_custom_field(::Salesforce::Contact::ID_FIELD)
  allow_staff_user_custom_field(::Salesforce::Lead::ID_FIELD)
  register_topic_custom_field_type(::CaseMixin::HAS_SALESFORCE_CASE, :boolean)
  CategoryList.preloaded_topic_custom_fields << ::CaseMixin::HAS_SALESFORCE_CASE
  Search.preloaded_topic_custom_fields << ::CaseMixin::HAS_SALESFORCE_CASE

  on(:site_setting_changed) do |name|
    next if ::Salesforce::Api::CREDENTIAL_SETTINGS.exclude?(name)

    ::Salesforce::Api.reset_access_token_cache!
  end

  on(:user_created) do |user, opts|
    if user.staged?
      DiscourseCrm::ConfigurationScheduler.enqueue_user(user, reason: "join", inbound: true)
    end
    if SiteSetting.salesforce_enabled && ::Salesforce::Api.has_credentials?
      Jobs.enqueue(:sync_salesforce_user, user_id: user.id)
    end
  end

  on(:user_confirmed_email) do |user, scope|
    DiscourseCrm::ConfigurationScheduler.enqueue_user(user, reason: "change", inbound: true)
    DiscourseCrm::OutboundTopicsFlow.enabled.each do |flow|
      flow.resume_for_authors([user.id], email_confirmed: true)
    end
    if scope == EmailToken.scopes[:signup] && SiteSetting.salesforce_enabled &&
         ::Salesforce::Api.has_credentials?
      Jobs.enqueue(:sync_salesforce_user, user_id: user.id)
    end
  end

  add_model_callback(User, :after_commit, on: :update) do
    if saved_change_to_active?(from: false, to: true)
      DiscourseCrm::ConfigurationScheduler.enqueue_user(self, reason: "join", inbound: true)
    end
    if saved_change_to_active?(from: false, to: true) && SiteSetting.salesforce_enabled &&
         ::Salesforce::Api.has_credentials?
      Jobs.enqueue(:sync_salesforce_user, user_id: self.id)
    end
  end

  on(:user_added_to_group) do |user, group, **opts|
    DiscourseCrm::ConfigurationScheduler.enqueue_user(
      user,
      reason: "join",
      group_id: group.id,
      inbound: false,
    )
    DiscourseCrm::ConfigurationScheduler.enqueue_user(
      user,
      reason: "change",
      excluding_group_id: group.id,
      inbound: false,
    )
  end

  # Historical values must be scrubbed even when CRM syncing is disabled.
  # rubocop:disable Discourse/Plugins/UsePluginInstanceOn
  DiscourseEvent.on(:user_anonymized) do |user:, **|
    DiscourseCrm::SyncAttempt.scrub_rejected_values(user.id)
    DiscourseCrm::RecordLink.where(user_id: user.id, direction: "inbound").delete_all
    DiscourseCrm::SegmentMember.where(user_id: user.id).delete_all
  end

  DiscourseEvent.on(:user_destroyed) do |user|
    DiscourseCrm::SyncAttempt.scrub_rejected_values(user.id)
    DiscourseCrm::SegmentMember.where(user_id: user.id).delete_all
  end
  # rubocop:enable Discourse/Plugins/UsePluginInstanceOn

  on(:user_updated) do |user, changed_fields = []|
    DiscourseCrm::ConfigurationScheduler.enqueue_user(
      user,
      reason: "change",
      inbound: Array(changed_fields).include?("email"),
    )
  end

  on(:group_destroyed) do |group, *|
    DiscourseCrm::Segment.where(group_id: group.id).update_all(
      group_id: nil,
      remove_unmatched: false,
    )
  end

  TopicView.on_preload do |topic_view|
    next if !enabled?

    topic_view.set_preloaded_post_data(
      :crm_card,
      DiscourseCrm::Card.for_users(
        topic_view.posts.map(&:user_id).compact.uniq,
        guardian: topic_view.guardian,
      ),
    )
  end

  add_to_class(:guardian, :crm_card_segments) do
    @crm_card_segments ||= DiscourseCrm::Card.visible_segments(self)
  end

  add_to_class(:guardian, :can_manage_crm_card_templates?) do
    is_admin? && user.upcoming_change_enabled?(:enable_guided_sync_configuration)
  end

  add_to_class(:post_serializer, :crm_card_payload) do
    return @crm_card_payload if defined?(@crm_card_payload)
    @crm_card_payload =
      if (preloaded = topic_view&.preloaded_post_data(:crm_card))
        preloaded[object.user_id]
      elsif !serialized_as_list_item?
        DiscourseCrm::Card.for_users([object.user_id], guardian: scope)[object.user_id]
      end
  end

  add_to_class(:post_serializer, :serialized_as_list_item?) { @options.key?(:each_serializer) }

  add_to_serializer(
    :post,
    :crm_card,
    include_condition: -> { object.user_id.present? && crm_card_payload.present? },
  ) { crm_card_payload }

  on(:user_removed_from_group) do |user, group, *args|
    DiscourseCrm::ConfigurationScheduler.enqueue_user(user, reason: "change", inbound: false)
  end

  on(:user_first_logged_in) do |user|
    DiscourseCrm::ConfigurationScheduler.enqueue_user(user, reason: "change", inbound: true)
  end

  on(:salesforce_person_linked) do |user, object, _id, source_topic_id: nil, **_details|
    next unless object == "Contact"
    ::Salesforce::OutboundTopicsFlow.resume_for_authors([user.id], except_topic_id: source_topic_id)
  end

  on(:post_created) do |post, opts|
    topic = post.topic
    handled = DiscourseCrm::OutboundTopicsFlow.enabled.select { |flow| flow.post_created(post) }
    next unless SiteSetting.salesforce_enabled
    next if handled.include?(Salesforce::OutboundTopicsFlow)
    owner_id = topic.salesforce_case_configuration_id
    if topic.has_salesforce_case
      Jobs.enqueue(:create_case_comment, post_id: post.id)
    elsif owner_id
      Jobs.enqueue(:sync_case, topic_id: topic.id, configuration_id: owner_id.to_i)
    elsif SiteSetting.salesforce_automatic_case_sync_tags.present? &&
          (
            topic.tags.pluck(:name) & SiteSetting.salesforce_automatic_case_sync_tags.split("|")
          ).present?
      Jobs.enqueue(:sync_case, topic_id: topic.id)
    else
      Jobs.enqueue(:create_feed_item, post_id: post.id)
    end
  end

  on(:topic_tags_changed) do |topic, changes|
    DiscourseCrm::OutboundTopicsFlow.enabled.each do |flow|
      configuration = flow.matching(topic.tag_ids, topic.category_id)
      next unless configuration
      already_matched =
        configuration.matches_topic_scope?(
          Tag.where(name: changes[:old_tag_names]).pluck(:id),
          topic.category_id,
        )
      flow.enroll(topic, configuration, reassign_only: already_matched)
    end
  end

  on(:topic_category_changed) do |topic, previous_category|
    DiscourseCrm::OutboundTopicsFlow.enabled.each do |flow|
      configuration = flow.matching(topic.tag_ids, topic.category_id)
      next unless configuration
      already_matched = configuration.matches_topic_scope?(topic.tag_ids, previous_category&.id)
      flow.enroll(topic, configuration, reassign_only: already_matched)
    end
  end

  on(:post_edited) do |post|
    topic = post.topic
    next unless SiteSetting.salesforce_enabled
    sync_tags = SiteSetting.salesforce_automatic_case_sync_tags.split("|")

    next if sync_tags.empty?
    next if sync_tags.intersection(topic.tags.pluck(:name)).empty?

    Jobs.enqueue(:sync_case, topic_id: topic.id)
  end

  reloadable_patch do |plugin|
    UserEmail.include(DiscourseCrm::UserEmailExtension)
    User.prepend(DiscourseCrm::UserExtension)
    User.prepend(Salesforce::UserExtension)
    Topic.prepend(Salesforce::TopicExtension)
    TopicListItemSerializer.include(CaseMixin)
    SearchTopicListItemSerializer.include(CaseMixin)
    SuggestedTopicSerializer.include(CaseMixin)
    UserSummarySerializer::TopicSerializer.include(CaseMixin)
    ListableTopicSerializer.include(CaseMixin)
  end

  add_to_serializer(
    :topic_view,
    :hubspot_ticket,
    include_condition: -> { scope.is_staff? && Hubspot::SyncProvider.enabled? },
  ) { Hubspot::TicketStatus.for_topic(object.topic) if Hubspot::TicketStatus.linked?(object.topic) }

  add_to_serializer(
    :topic_view,
    :salesforce_case,
    include_condition: -> do
      SiteSetting.salesforce_enabled && scope.is_staff? && object.topic.has_salesforce_case
    end,
  ) { ::Salesforce::CaseSerializer.new(object.topic.salesforce_case, root: false).as_json }

  TopicList.preloaded_custom_fields << "has_salesforce_case"

  class ::OmniAuth::Strategies::Salesforce
    option :name, "salesforce"

    option :client_options,
           authorize_url: "/services/oauth2/authorize",
           token_url: "/services/oauth2/token"
  end
end

#
# Class is mostly cut and paste from MIT https://raw.githubusercontent.com/realdoug/omniauth-salesforce/master/lib/omniauth/strategies/salesforce.rb
class OmniAuth::Strategies::Salesforce < OmniAuth::Strategies::OAuth2
  MOBILE_USER_AGENTS = "webos|ipod|iphone|ipad|android|blackberry|mobile"

  option :authorize_options, %i[scope display immediate state prompt redirect_uri login_hint]

  def request_phase
    req = Rack::Request.new(@env)
    ua = req.user_agent.to_s
    if !options.has_key?(:display)
      mobile_request = ua.downcase =~ Regexp.new(MOBILE_USER_AGENTS)
      options[:display] = mobile_request ? "touch" : "page"
    end
    super
  end

  def auth_hash
    signed_value = access_token.params["id"] + access_token.params["issued_at"]
    raw_expected_signature =
      OpenSSL::HMAC.digest("sha256", options.client_secret.to_s, signed_value)
    expected_signature = Base64.strict_encode64 raw_expected_signature
    signature = access_token.params["signature"]
    fail! "Salesforce user id did not match signature!" unless signature == expected_signature
    super
  end

  uid { raw_info["user_id"] }

  info do
    {
      name: raw_info["display_name"],
      email: raw_info["email"],
      nickname: raw_info["nick_name"],
      first_name: raw_info["first_name"],
      last_name: raw_info["last_name"],
      location: "",
      description: "",
      image: raw_info["photos"]["thumbnail"] + "?oauth_token=#{access_token.token}",
      phone: "",
      urls: raw_info["urls"],
    }
  end

  credentials do
    hash = { token: access_token.token, instance_url: access_token.params["instance_url"] }
    hash.merge!(refresh_token: access_token.refresh_token) if access_token.refresh_token
    hash
  end

  def raw_info
    access_token.options[:mode] = :header
    @raw_info ||= access_token.post(access_token["id"]).parsed
  end

  extra do
    raw_info.merge(
      {
        "instance_url" => access_token.params["instance_url"],
        "pod" => access_token.params["instance_url"],
        "signature" => access_token.params["signature"],
        "issued_at" => access_token.params["issued_at"],
      },
    )
  end
end

class Auth::SalesforceAuthenticator < Auth::ManagedAuthenticator
  def name
    "salesforce"
  end

  def register_middleware(omniauth)
    omniauth.provider :salesforce,
                      setup:
                        lambda { |env|
                          opts = env["omniauth.strategy"].options
                          opts[:client_id] = SiteSetting.salesforce_consumer_key
                          opts[:client_secret] = SiteSetting.salesforce_client_secret
                          opts[:pkce] = true
                          opts[:redirect_uri] = "#{Discourse.base_url}/auth/salesforce/callback"
                          opts[:client_options][
                            :site
                          ] = SiteSetting.salesforce_authorization_server_url
                          opts[:client_options][:connection_build] = lambda do |builder|
                            if SiteSetting.salesforce_auth_verbose_logging
                              builder.response :logger,
                                               Rails.logger,
                                               {
                                                 bodies: true,
                                                 formatter: Auth::OauthFaradayFormatter,
                                               }
                            end
                            builder.request :url_encoded
                            builder.adapter FinalDestination::FaradayAdapter
                          end
                        }
  end

  def enable_setting
    :salesforce_login_enabled
  end

  def required_settings
    %i[salesforce_consumer_key salesforce_client_secret salesforce_authorization_server_url]
  end

  # salesforce doesn't return unverified emails in their API so we can assume
  # the email we get from them is verified
  def primary_email_verified?(auth_token)
    true
  end
end

auth_provider icon: "fab-salesforce",
              frame_width: 840,
              frame_height: 570,
              authenticator: Auth::SalesforceAuthenticator.new
