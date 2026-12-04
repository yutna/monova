# frozen_string_literal: true

require "rails_helper"

# AUTH-02, AUTH-13, DATA-03, DATA-07: a machine client belongs to one tenant
# and stores only the digest of its secret. Row-level security keeps it in its
# tenant, the unique index keeps its public client ID unique, the check
# constraint keeps the previous secret and its expiry together, and deleting
# the membership that owns it does not delete it.
RSpec.describe Monova::Core::MachineClient do
  include ActiveSupport::Testing::TimeHelpers

  let(:tenant) { Monova::Core::Tenant.create!(name: "Acme") }
  let(:other_tenant) { Monova::Core::Tenant.create!(name: "Other") }
  let(:user) { create(:core_user) }
  let(:membership) do
    in_tenant(tenant.id) do
      Monova::Core::Membership.create!(user: user, role: "owner", status: "active")
    end
  end
  let(:attributes) { { name: "Billing sync", owner_membership: membership } }

  def in_tenant(tenant_id, &block)
    Monova::Core::Tenancy.with_tenant(tenant_id, &block)
  end

  def create_in(tenant_id, values = attributes)
    in_tenant(tenant_id) { described_class.create!(values) }
  end

  def build_in(tenant_id, values = attributes)
    in_tenant(tenant_id) do
      machine_client = described_class.new(values)
      machine_client.valid?
      machine_client
    end
  end

  def stored_row(machine_client, tenant_id)
    sql = "SELECT * FROM core_machine_clients WHERE id = #{described_class.connection.quote(machine_client.id)}"

    in_tenant(tenant_id) { described_class.connection.select_one(sql) }
  end

  def save_invalid_in(tenant_id, values)
    in_tenant(tenant_id) { described_class.new(values).save!(validate: false) }
  end

  def revoked_client_with_secrets(tenant_id)
    machine_client = create_in(tenant_id)
    previous_secret = machine_client.secret
    in_tenant(tenant_id) { machine_client.rotate_secret!(expires_at: 1.day.from_now) }
    current_secret = machine_client.secret
    in_tenant(tenant_id) { machine_client.update!(revoked_at: Time.current) }
    [ machine_client, current_secret, previous_secret ]
  end

  it "connects as the runtime role" do
    expect(described_class.connection.select_value("SELECT current_user")).to eq("monova_app")
  end

  it "fills tenant_id from the transaction's tenant" do
    machine_client = create_in(tenant.id)

    reloaded = in_tenant(tenant.id) { machine_client.reload }

    expect(reloaded.tenant_id).to eq(tenant.id)
  end

  it "is invisible inside another tenant" do
    machine_client = create_in(tenant.id)

    found = in_tenant(other_tenant.id) { described_class.find_by(id: machine_client.id) }

    expect(found).to be_nil
  end

  it "is invisible without a tenant" do
    machine_client = create_in(tenant.id)

    expect(described_class.find_by(id: machine_client.id)).to be_nil
  end

  it "refuses a duplicate client_id at the database" do
    existing = create_in(tenant.id)
    duplicate = described_class.new(existing.attributes.except("id", "tenant_id"))

    expect { in_tenant(tenant.id) { duplicate.save!(validate: false) } }
      .to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "stores the plain secret in no column of the row" do
    machine_client = create_in(tenant.id)

    expect(stored_row(machine_client, tenant.id).values).not_to include(machine_client.secret)
  end

  it "stores only the digest of the secret" do
    machine_client = create_in(tenant.id)

    expect(stored_row(machine_client, tenant.id)["secret_digest"])
      .to eq(Monova::Core::OpaqueToken.digest(machine_client.secret))
  end

  it "starts the client ID with monova_mc_" do
    machine_client = create_in(tenant.id)

    expect(machine_client.client_id).to match(/\Amonova_mc_[1-9A-HJ-NP-Za-km-z]+\z/)
  end

  it "starts the secret with monova_cs_" do
    machine_client = create_in(tenant.id)

    expect(machine_client.secret).to match(/\Amonova_cs_[1-9A-HJ-NP-Za-km-z]+\z/)
  end

  it "accepts the current secret" do
    machine_client = create_in(tenant.id)

    expect(machine_client.secret_matches?(machine_client.secret)).to be(true)
  end

  it "accepts the previous secret until its expiry" do
    machine_client = create_in(tenant.id)
    first_secret = machine_client.secret
    in_tenant(tenant.id) { machine_client.rotate_secret!(expires_at: 1.hour.from_now) }

    expect(machine_client.secret_matches?(first_secret)).to be(true)
  end

  it "refuses the previous secret after its expiry" do
    machine_client = create_in(tenant.id)
    first_secret = machine_client.secret
    in_tenant(tenant.id) { machine_client.rotate_secret!(expires_at: 1.hour.from_now) }

    travel(2.hours) { expect(machine_client.secret_matches?(first_secret)).to be(false) }
  end

  it "refuses the old secret when a rotation keeps no overlap" do
    machine_client = create_in(tenant.id)
    first_secret = machine_client.secret

    in_tenant(tenant.id) { machine_client.rotate_secret! }

    expect(machine_client.secret_matches?(first_secret)).to be(false)
  end

  it "refuses the current and previous secret once the client is revoked",
    :aggregate_failures do
    machine_client, current_secret, previous_secret = revoked_client_with_secrets(tenant.id)

    expect(machine_client.secret_matches?(current_secret)).to be(false)
    expect(machine_client.secret_matches?(previous_secret)).to be(false)
  end

  it "refuses every secret on a revoked client from the lookup", :aggregate_failures do
    machine_client, current_secret, previous_secret = revoked_client_with_secrets(tenant.id)
    looked_up = described_class.find_by_presented_client_id(machine_client.client_id)

    expect(looked_up.revoked_at).to be_present
    expect(looked_up.secret_matches?(current_secret)).to be(false)
    expect(looked_up.secret_matches?(previous_secret)).to be(false)
  end

  it "raises for rotate_secret! outside the client's tenant and leaves the row unchanged",
    :aggregate_failures do
    machine_client = create_in(tenant.id)
    before = stored_row(machine_client, tenant.id)

    expect { machine_client.rotate_secret! }
      .to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)

    expect(stored_row(machine_client, tenant.id)).to eq(before)
  end

  it "refuses a rotation with an expiry later than 7 days" do
    machine_client = create_in(tenant.id)

    expect { in_tenant(tenant.id) { machine_client.rotate_secret!(expires_at: 8.days.from_now) } }
      .to raise_error(ArgumentError, /7 days/)
  end

  it "answers false for a secret that is not a string" do
    machine_client = create_in(tenant.id)

    answers = [ nil, :secret, 42 ].map { |candidate| machine_client.secret_matches?(candidate) }

    expect(answers).to all(be(false))
  end

  it "keeps the client when its owner membership is deleted" do
    machine_client = create_in(tenant.id)

    in_tenant(tenant.id) { membership.destroy! }

    reloaded = in_tenant(tenant.id) { described_class.find(machine_client.id) }

    expect(reloaded.owner_membership_id).to be_nil
  end

  it "marks a looked-up machine client read-only" do
    machine_client = create_in(tenant.id)

    found = described_class.find_by_presented_client_id(machine_client.client_id)

    expect(found).to be_readonly
  end

  it "writes to a looked-up machine client inside its tenant" do
    machine_client = create_in(tenant.id)
    before = stored_row(machine_client, tenant.id)["secret_digest"]
    looked_up = described_class.find_by_presented_client_id(machine_client.client_id)

    looked_up.with_tenant(&:rotate_secret!)

    expect(stored_row(machine_client, tenant.id)["secret_digest"]).not_to eq(before)
  end

  it "rejects a blank name" do
    machine_client = build_in(tenant.id, attributes.merge(name: ""))

    expect(machine_client.errors[:name]).to include("can't be blank")
  end

  it "reports a repeated client_id on the client_id field" do
    existing = create_in(tenant.id)
    duplicate = build_in(tenant.id, attributes.merge(client_id: existing.client_id))

    expect(duplicate.errors[:client_id]).to include("has already been taken")
  end

  it "rejects a previous expiry without a previous digest" do
    machine_client = build_in(tenant.id, attributes.merge(previous_secret_expires_at: 1.day.from_now))

    expect(machine_client.errors[:previous_secret_digest]).to include("can't be blank")
  end

  it "rejects a previous digest without an expiry" do
    machine_client = build_in(tenant.id, attributes.merge(previous_secret_digest: "digest"))

    expect(machine_client.errors[:previous_secret_expires_at]).to include("can't be blank")
  end

  # AUTH-13, DATA-07: a machine client never holds a scope that manages
  # tokens, memberships or machine clients.
  %w[
    core:tokens:read
    core:tokens:write
    core:memberships:read
    core:memberships:write
    core:machine_clients:read
    core:machine_clients:write
  ].each do |scope|
    it "reports the #{scope} scope on a machine client" do
      machine_client = build_in(tenant.id, attributes.merge(scopes: [ scope ]))

      expect(machine_client.errors[:scopes]).to include("cannot include #{scope}")
    end

    it "refuses the #{scope} scope on a machine client at the database" do
      values = create_in(tenant.id).attributes.except("id", "tenant_id")
        .merge("scopes" => [ scope ])

      expect { save_invalid_in(tenant.id, values) }
        .to raise_error(ActiveRecord::StatementInvalid, /core_machine_clients_forbidden_scopes/)
    end
  end

  it "saves a machine client with an allowed scope", :aggregate_failures do
    machine_client = create_in(tenant.id, attributes.merge(scopes: [ "billing:invoices:read" ]))

    expect(machine_client).to be_persisted
    expect(machine_client.scopes).to eq([ "billing:invoices:read" ])
  end
end
