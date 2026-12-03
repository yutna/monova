# frozen_string_literal: true

require "rails_helper"

RSpec.describe Monova::Core::OpaqueToken do
  describe ".generate" do
    it "gives an access token its prefix and a base58 random part" do
      token = described_class.generate(:access)

      expect(token.value).to match(/\Amonova_at_[1-9A-HJ-NP-Za-km-z]+\z/)
    end

    it "gives a refresh token its prefix and a base58 random part" do
      token = described_class.generate(:refresh)

      expect(token.value).to match(/\Amonova_rt_[1-9A-HJ-NP-Za-km-z]+\z/)
    end

    it "generates two different tokens" do
      first = described_class.generate(:access)
      second = described_class.generate(:access)

      expect(first.value).not_to eq(second.value)
    end
  end

  describe "#digest" do
    it "equals HMAC-SHA256 with the configured key" do
      token = described_class.generate(:access)
      digest = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.config.x.core.token_digest_key, token.value)

      expect(token.digest).to eq(digest)
    end

    it "falls back to the token digest key in credentials" do
      allow(Rails.application.config.x.core).to receive(:token_digest_key).and_return(nil)
      allow(Rails.application.credentials).to receive(:dig).with(:core, :token_digest_key)
        .and_return("credentials-token-key")
      digest = OpenSSL::HMAC.hexdigest("SHA256", "credentials-token-key", "monova_at_value")

      expect(described_class.parse("monova_at_value").digest).to eq(digest)
    end

    it "raises when no token digest key is configured" do
      allow(Rails.application.config.x.core).to receive(:token_digest_key).and_return(nil)
      allow(Rails.application.credentials).to receive(:dig)
        .with(:core, :token_digest_key).and_return(nil)

      expect { described_class.parse("monova_at_value").digest }
        .to raise_error(KeyError, /token_digest_key/)
    end
  end

  describe ".parse" do
    it "tells the kind from the prefix" do
      expect(described_class.parse("monova_at_value").kind).to eq(:access)
    end

    it "returns nil for a non-string, an empty string or an unknown prefix" do
      values = [ nil, :access, "", "acme_at_value", "monova_xx_value" ]

      expect(values.map { |value| described_class.parse(value) }).to all(be_nil)
    end
  end
end
