# frozen_string_literal: true

require "rails_helper"

# AUTH-03, AUTH-13, DOM-02: revoking a machine client sets its revoked_at
# once and revokes every token it still has open, leaving other clients' and
# users' tokens alone.
RSpec.describe Monova::Core::RevokeMachineClient do
  include ActiveSupport::Testing::TimeHelpers

  let(:tenant) { Monova::Core::Tenant.create!(name: "Acme") }
  let(:user) { create(:core_user) }
  let(:machine_client) do
    in_tenant(tenant.id) { Monova::Core::MachineClient.create!(name: "Billing sync") }
  end
  let(:other_client) do
    in_tenant(tenant.id) { Monova::Core::MachineClient.create!(name: "Reports") }
  end

  def in_tenant(tenant_id, &block)
    Monova::Core::Tenancy.with_tenant(tenant_id, &block)
  end

  def issue_machine_token(client)
    in_tenant(tenant.id) { Monova::Core::Token.issue(kind: "access", machine_client: client) }
  end

  def issue_user_token
    in_tenant(tenant.id) do
      Monova::Core::Token.issue(
        kind: "access", user: user, client_app_id: "monova_app",
        family_id: SecureRandom.uuid
      )
    end
  end

  def revoke
    in_tenant(tenant.id) do
      described_class.call(principal: user, tenant: tenant, machine_client: machine_client)
    end
  end

  def revoke_outside_tenant(client)
    described_class.call(principal: user, tenant: tenant, machine_client: client)
  end

  def revoked_at_after(time)
    travel_to(time) { revoke }
    stored_client.revoked_at
  end

  def stored_client
    in_tenant(tenant.id) { Monova::Core::MachineClient.find(machine_client.id) }
  end

  def stored_token(token)
    in_tenant(tenant.id) { Monova::Core::Token.find(token.id) }
  end

  def issued_tokens
    {
      client: issue_machine_token(machine_client),
      other: issue_machine_token(other_client),
      user: issue_user_token
    }
  end

  def expect_other_tokens_active(tokens)
    expect(stored_token(tokens[:other]).revoked_at).to be_nil
    expect(stored_token(tokens[:user]).revoked_at).to be_nil
  end

  def expect_no_secret_matches(record, secrets)
    expect(secrets.map { |secret| record.secret_matches?(secret) }).to all(be(false))
  end

  def revoked_client_with_secrets
    previous_secret = machine_client.secret
    in_tenant(tenant.id) { machine_client.rotate_secret!(expires_at: 1.day.from_now) }
    current_secret = machine_client.secret
    revoke
    [ machine_client, [ current_secret, previous_secret ] ]
  end

  it "sets revoked_at and keeps the first time on a second revocation",
    :aggregate_failures do
    first = revoked_at_after(Time.zone.parse("2026-12-04 12:00"))
    revoked_at_after(Time.zone.parse("2026-12-04 13:00"))

    expect(first).to be_present
    expect(stored_client.revoked_at).to eq(first)
  end

  it "returns the revoked client", :aggregate_failures do
    result = revoke

    expect(result).to be(machine_client)
    expect(result.revoked_at).to be_present
  end

  it "revokes the client's active tokens and leaves another client's and a user's tokens active",
    :aggregate_failures do
    tokens = issued_tokens

    revoke

    expect(stored_token(tokens[:client]).revoked_at).to be_present
    expect_other_tokens_active(tokens)
  end

  it "refuses the current and previous secret after revocation, also from the lookup",
    :aggregate_failures do
    client, secrets = revoked_client_with_secrets
    looked_up = Monova::Core::MachineClient.find_by_presented_client_id(client.client_id)

    expect(looked_up.revoked_at).to be_present
    expect_no_secret_matches(client, secrets)
    expect_no_secret_matches(looked_up, secrets)
  end

  it "fails outside its tenant and leaves the client and its tokens unchanged",
    :aggregate_failures do
    expect_revoke_outside_tenant_to_fail
  end

  def expect_revoke_outside_tenant_to_fail
    client = in_tenant(tenant.id) { Monova::Core::MachineClient.find(machine_client.id) }
    token = issue_machine_token(client)

    expect { revoke_outside_tenant(client) }.to raise_error(Monova::Core::Tenancy::NoTenant)
    expect(stored_client.revoked_at).to be_nil
    expect(stored_token(token).revoked_at).to be_nil
  end
end
