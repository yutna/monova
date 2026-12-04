# frozen_string_literal: true

require "rails_helper"

# AUTH-02, AUTH-03, AUTH-13, DOM-02: rotating a machine client's secret
# replaces the secret, revokes every token the client still has open, and
# keeps the previous secret valid only inside its overlap. A revoked client
# and an overlap over 7 days are refused before anything changes.
RSpec.describe Monova::Core::RotateMachineClientSecret do
  include ActiveSupport::Testing::TimeHelpers

  let(:tenant) { Monova::Core::Tenant.create!(name: "Acme") }
  let(:user) { create(:core_user) }
  let(:machine_client) do
    in_tenant(tenant.id) { Monova::Core::MachineClient.create!(name: "Billing sync") }
  end
  let!(:previous_secret) { machine_client.secret }
  let!(:tokens) { issued_tokens }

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

  def issued_tokens
    other_client = in_tenant(tenant.id) do
      Monova::Core::MachineClient.create!(name: "Reports")
    end

    {
      client: issue_machine_token(machine_client),
      other: issue_machine_token(other_client),
      user: issue_user_token
    }
  end

  def rotate(previous_secret_expires_at: nil)
    in_tenant(tenant.id) do
      described_class.call(
        principal: user, tenant: tenant, machine_client: machine_client,
        previous_secret_expires_at: previous_secret_expires_at
      )
    end
  end

  def rotate_outside_tenant(client)
    described_class.call(
      principal: user, tenant: tenant, machine_client: client, previous_secret_expires_at: nil
    )
  end

  def stored_client
    in_tenant(tenant.id) { Monova::Core::MachineClient.find(machine_client.id) }
  end

  def stored_token(token)
    in_tenant(tenant.id) { Monova::Core::Token.find(token.id) }
  end

  def expect_other_tokens_active
    expect(stored_token(tokens[:other]).revoked_at).to be_nil
    expect(stored_token(tokens[:user]).revoked_at).to be_nil
  end

  def expect_invalid_overlap
    expect do
      rotate(previous_secret_expires_at: 7.days.from_now + 1.second)
    end.to raise_error(Monova::Core::Invalid) do |error|
      expect(error.errors[:previous_secret_expires_at]).to be_present
    end
  end

  def expect_secret_overlap(rotated)
    expect(rotated.secret_matches?(rotated.secret)).to be(true)
    expect(rotated.secret_matches?(previous_secret)).to be(true)

    travel(8.days) do
      expect(rotated.secret_matches?(rotated.secret)).to be(true)
      expect(rotated.secret_matches?(previous_secret)).to be(false)
    end
  end

  it "rotates with no overlap, revokes the client's tokens and leaves other tokens active",
    :aggregate_failures do
    rotated = rotate

    expect(rotated.secret).not_to eq(previous_secret)
    expect(stored_token(tokens[:client]).revoked_at).to be_present
    expect_other_tokens_active
  end

  it "rotates with a 7-day overlap, revokes the client's tokens and leaves other tokens active",
    :aggregate_failures do
    rotate(previous_secret_expires_at: 7.days.from_now)

    expect(stored_token(tokens[:client]).revoked_at).to be_present
    expect_other_tokens_active
  end

  it "lets the new secret match and the previous one only inside its overlap" do
    rotated = rotate(previous_secret_expires_at: 7.days.from_now)

    expect_secret_overlap(rotated)
  end

  context "when the client is revoked" do
    before { in_tenant(tenant.id) { machine_client.update!(revoked_at: 1.hour.ago) } }

    it "raises Conflict with core_machine_client_revoked", :aggregate_failures do
      expect do
        rotate(previous_secret_expires_at: 1.day.from_now)
      end.to raise_error(Monova::Core::Conflict) do |error|
        expect(error.code).to eq(:core_machine_client_revoked)
      end
    end
  end

  it "refuses an overlap over 7 days and leaves the client and its tokens unchanged",
    :aggregate_failures do
    before_digest = stored_client.secret_digest

    expect_invalid_overlap

    expect(stored_client.secret_digest).to eq(before_digest)
    expect(stored_client.revoked_at).to be_nil
    expect(stored_token(tokens[:client]).revoked_at).to be_nil
  end

  it "fails outside its tenant and leaves the secret and its tokens unchanged",
    :aggregate_failures do
    expect_rotate_outside_tenant_to_fail
  end

  def expect_rotate_outside_tenant_to_fail
    client = in_tenant(tenant.id) { Monova::Core::MachineClient.find(machine_client.id) }
    before_digest = stored_client.secret_digest

    expect { rotate_outside_tenant(client) }.to raise_error(Monova::Core::Tenancy::NoTenant)
    expect(stored_client.secret_digest).to eq(before_digest)
    expect(stored_token(tokens[:client])).to be_active
  end
end
