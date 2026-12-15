# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe "HubSpot ticket status" do
  include_context "with hubspot spec helper"

  fab!(:admin)
  fab!(:topic)
  fab!(:first_post) { Fabricate(:post, topic:) }

  it "keeps a long pipeline compact and lets staff inspect every stage" do
    labels = [
      "New",
      "Waiting on contact",
      "Waiting on us",
      "New status",
      "Contact with Discourse Dev",
      "Contact with Discourse Support",
      "Contact with Discourse Finance",
      "Call Ghostbusters!",
      "Closed",
    ]
    stages = labels.map.with_index { |label, index| { id: index.to_s, label: } }
    topic.upsert_custom_fields(
      Hubspot::OutboundTopicsFlow::TICKET_FIELD => "123456789012",
      Hubspot::OutboundTopicsFlow::ACCOUNT_FIELD => "12345",
      Hubspot::TicketStatus::FIELD => { stage_id: "7", stages: }.to_json,
    )
    sign_in(admin)
    PageObjects::Pages::Topic.new.visit_topic(topic)
    within(".hubspot-ticket") do
      expect(page).to have_css("summary", exact_text: "Call Ghostbusters!")
      expect(page).to have_no_text("Contact with Discourse Finance")
      expect(page).to have_css(".hubspot-ticket__segment.is-reached", count: 8)
      all(".hubspot-ticket__segment-trigger", count: 9)[4].hover
    end
    find(".hubspot-ticket__stage-preview").hover
    within(".hubspot-ticket__stage-preview") do
      expect(page).to have_text("Contact with Discourse Dev")
      expect(page).to have_text("Stage 5 of 9")
    end
    find(".hubspot-ticket__summary").hover
    expect(page).to have_no_css(".hubspot-ticket__stage-preview")
    within(".hubspot-ticket") do
      find("summary").send_keys(:enter)
      expect(page).to have_css("li", count: 9)
      expect(page).to have_css('li[aria-current="step"]', text: "Call Ghostbusters!")
      find("summary").send_keys(:space)
      expect(page).to have_no_css("li")
    end
    resize_window(width: 390) do
      expect(page).to have_no_css(".hubspot-ticket__segment-trigger")
      expect(page).to have_css(".hubspot-ticket__summary", text: "Stage 8 of 9")
      find(".hubspot-ticket__summary").click
      expect(page).to have_css(".hubspot-ticket__list li", count: 9)
    end
  end

  it "refreshes a linked ticket from the topic menu with Salesforce disabled" do
    SiteSetting.salesforce_enabled = false
    stub_ticket_pipeline
    stub_request(:get, hubspot_url("objects/tickets/123456789")).with(
      query: {
        properties: "hs_pipeline,hs_pipeline_stage",
      },
    ).to_return(
      body: { id: "123456789", properties: { hs_pipeline: "7", hs_pipeline_stage: "9" } }.to_json,
    )
    topic.upsert_custom_fields(
      Hubspot::OutboundTopicsFlow::TICKET_FIELD => "123456789",
      Hubspot::OutboundTopicsFlow::ACCOUNT_FIELD => "12345",
    )
    sign_in(admin)
    topic_page = PageObjects::Pages::Topic.new
    topic_page.visit_topic(topic)
    expect(page).to have_css(".hubspot-ticket", text: "HubSpot ticket")
    topic_page.click_admin_menu_button
    find(".topic-admin-hubspot-ticket").click
    expect(page).to have_css('.hubspot-ticket [aria-current="step"]', text: "Closed")
    page.refresh
    expect(page).to have_css('.hubspot-ticket [aria-current="step"]', text: "Closed")
  end
end
