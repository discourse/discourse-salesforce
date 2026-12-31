# frozen_string_literal: true

Salesforce::Engine.routes.draw do
  get "/admin/guided-sync/activity" => "/discourse_crm/sync_activity#attempts"
  post "/admin/guided-sync/activity/:id/reconcile" => "/discourse_crm/topic_reconciliations#create"
  post "/admin/guided-sync/activity/:id/retry" => "/discourse_crm/sync_activity#retry_post"
  post "/persons/create" => "persons#create"
  delete "/persons/lead" => "persons#unlink_lead"
  delete "/persons/contact" => "persons#unlink_contact"
  post "/hubspot/tickets/sync" => "/hubspot/tickets#sync"
  delete "/hubspot/tickets/:id" => "/hubspot/tickets#destroy"
  post "/cases/sync" => "cases#sync"
  delete "/cases/:id" => "cases#destroy"
  get "/admin/guided-sync/topic-access" => "fields#topic_access"
  get "/admin/guided-sync/fields" => "fields#index"
  get "/admin/hubspot/topic-access" => "/hubspot/properties#topic_access"
  get "/admin/hubspot/properties" => "/hubspot/properties#index"
  get "/admin/guided-sync/providers/:provider/pull-fields" =>
        "/discourse_crm/sync_configuration#pull_fields"
  post "/admin/guided-sync/matching-topic-count" =>
         "/discourse_crm/sync_configuration#matching_topic_count"
  get "/admin/guided-sync/groups" => "/discourse_crm/sync_configuration#groups"
  get "/admin/guided-sync/configurations" => "/discourse_crm/sync_configuration#configurations"
  post "/admin/guided-sync/configurations" => "/discourse_crm/sync_configuration#save_configuration"
  put "/admin/guided-sync/configurations/:id" =>
        "/discourse_crm/sync_configuration#save_configuration"
  delete "/admin/guided-sync/configurations/:id" =>
           "/discourse_crm/sync_configuration#destroy_configuration"
  get "/admin/guided-sync/segments" => "/discourse_crm/segments#index"
  post "/admin/guided-sync/segments" => "/discourse_crm/segments#create"
  post "/admin/guided-sync/segments/preview" => "/discourse_crm/segments#preview"
  put "/admin/guided-sync/segments/:id" => "/discourse_crm/segments#update"
  delete "/admin/guided-sync/segments/:id" => "/discourse_crm/segments#destroy"
  get "/admin/guided-sync/card-templates" => "/discourse_crm/card_templates#index"
  get "/admin/guided-sync/card-templates/samples" => "/discourse_crm/card_templates#samples"
  post "/admin/guided-sync/card-templates" => "/discourse_crm/card_templates#create"
  put "/admin/guided-sync/card-templates/:id" => "/discourse_crm/card_templates#update"
  delete "/admin/guided-sync/card-templates/:id" => "/discourse_crm/card_templates#destroy"
  get "/posts/:post_id/crm-card" => "/discourse_crm/cards#show"
  get "/admin/authorize" => "admin#authorize"
end

Discourse::Application.routes.draw do
  get "/admin/plugins/discourse-salesforce/activity" => "discourse_crm/sync_activity#index",
      :constraints => AdminConstraint.new

  mount ::Salesforce::Engine, at: "salesforce"

  %w[data-sync segments].each do |path|
    get "/admin/plugins/discourse-salesforce/#{path}" => "discourse_crm/sync_configuration#index",
        :constraints => AdminConstraint.new
  end
  %w[data-sync/users-push data-sync/users-pull data-sync/topics-push segments].each do |path|
    get "/admin/plugins/discourse-salesforce/#{path}/new" =>
          "discourse_crm/sync_configuration#index",
        :constraints => AdminConstraint.new
    get "/admin/plugins/discourse-salesforce/#{path}/:id/edit" =>
          "discourse_crm/sync_configuration#index",
        :constraints => AdminConstraint.new
  end

  %w[card-templates card-templates/new card-templates/:id/edit].each do |path|
    get "/admin/plugins/discourse-salesforce/#{path}" => "discourse_crm/sync_configuration#index",
        :constraints => AdminConstraint.new
  end
end
