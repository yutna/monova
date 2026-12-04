# frozen_string_literal: true

require "rails_helper"

module CommandProbe
  # A command with no use case of its own: it proves the entry point only.
  class Echo < Monova::Core::Command
    def call(principal:, tenant:, value:)
      { principal: principal, tenant: tenant, value: value }
    end
  end
end

RSpec.describe Monova::Core::Command do
  describe ".call" do
    it "passes its keyword arguments to #call and returns its result" do
      result = CommandProbe::Echo.call(principal: :user, tenant: :tenant, value: 42)

      expect(result).to eq(principal: :user, tenant: :tenant, value: 42)
    end
  end

  describe "#call" do
    it "raises NotImplementedError on the base class" do
      expect { described_class.new.call(principal: :user, tenant: :tenant) }
        .to raise_error(NotImplementedError, /must define #call/)
    end
  end
end
