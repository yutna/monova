# frozen_string_literal: true

require "rails_helper"

module CommandProbe
  # A command with no use case of its own: it proves the entry point only.
  class Echo < Monova::Core::Command
    class << self
      attr_accessor :calls
    end

    self.calls = 0

    def call(**kwargs)
      self.class.calls += 1
      kwargs
    end
  end
end

RSpec.describe Monova::Core::Command do
  let(:tenant_a) { Monova::Core::Tenant.create!(name: "Tenant A") }
  let(:tenant_b) { Monova::Core::Tenant.create!(name: "Tenant B") }

  def in_tenant(tenant_id, &block)
    Monova::Core::Tenancy.with_tenant(tenant_id, &block)
  end

  def call_echo(tenant)
    CommandProbe::Echo.call(principal: :user, tenant: tenant, value: 42)
  end

  before { CommandProbe::Echo.calls = 0 }

  describe ".call" do
    it "passes its keyword arguments to #call and returns its result" do
      result = in_tenant(tenant_a.id) { call_echo(tenant_a) }

      expect(result).to eq(principal: :user, tenant: tenant_a, value: 42)
    end

    it "raises NoTenant when no tenant is set and does not run #call", :aggregate_failures do
      expect { call_echo(tenant_a) }.to raise_error(Monova::Core::Tenancy::NoTenant)

      expect(CommandProbe::Echo.calls).to eq(0)
    end

    it "raises TenantConflict when the transaction works for another tenant and does not run #call",
      :aggregate_failures do
      expect { in_tenant(tenant_b.id) { call_echo(tenant_a) } }
        .to raise_error(Monova::Core::Tenancy::TenantConflict)

      expect(CommandProbe::Echo.calls).to eq(0)
    end
  end

  describe "#call" do
    it "raises NotImplementedError on the base class" do
      expect { described_class.new.call(principal: :user, tenant: :tenant) }
        .to raise_error(NotImplementedError, /must define #call/)
    end
  end
end
