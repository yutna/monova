# frozen_string_literal: true

require "rails_helper"

# DATA-13, SEC-07: the request log must not carry a token or a client secret,
# so the parameter filter hides every name that holds one.
RSpec.describe ActiveSupport::ParameterFilter do
  subject(:filter) do
    described_class.new(Rails.application.config.filter_parameters)
  end

  it "hides an access token" do
    expect(filter.filter(access_token: "monova_at_value")).to eq(access_token: "[FILTERED]")
  end

  it "hides a refresh token" do
    expect(filter.filter(refresh_token: "monova_rt_value")).to eq(refresh_token: "[FILTERED]")
  end

  it "hides a client secret" do
    expect(filter.filter(client_secret: "secret-value")).to eq(client_secret: "[FILTERED]")
  end
end
