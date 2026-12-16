# frozen_string_literal: true

class Salesforce::CaseSerializer < ApplicationSerializer
  attributes :id, :uid, :number, :status, :stages

  def stages
    Salesforce::Api.cached_case_stages
  end
end
