# frozen_string_literal: true

require "rails_helper"

# AUTH-01, AUTH-03, DATA-03, DATA-07: a token belongs to one tenant and names
# exactly one principal. It is stored only as its digest, carries its kind,
# scopes and lifetime, and is active only while it is neither revoked nor
# expired. Row-level security keeps it in its tenant; the check constraints
# hold the principal rules the model mirrors in its validations.
RSpec.describe Monova::Core::Token do
  include ActiveSupport::Testing::TimeHelpers

  let(:tenant) { Monova::Core::Tenant.create!(name: "Acme") }
  let(:other_tenant) { Monova::Core::Tenant.create!(name: "Other") }
  let(:user) { create(:core_user) }
  let(:machine_client) do
    in_tenant(tenant.id) { Monova::Core::MachineClient.create!(name: "Billing sync") }
  end

  def client_app_id
    "monova_app"
  end

  def family_id
    "01932d6b-5c8a-7a2b-8c4d-0123456789ab"
  end

  def in_tenant(tenant_id, &block)
    Monova::Core::Tenancy.with_tenant(tenant_id, &block)
  end

  def issue_in(tenant_id, **options)
    defaults = { kind: "access", user: user, client_app_id: client_app_id, family_id: family_id }

    in_tenant(tenant_id) { described_class.issue(**defaults.merge(options)) }
  end

  def issue_for_machine_client_in(tenant_id, **options)
    issue_in(tenant_id, user: nil, machine_client: machine_client,
      client_app_id: nil, family_id: nil, **options)
  end

  def build_in(tenant_id, values)
    in_tenant(tenant_id) do
      token = described_class.new(values)
      token.valid?
      token
    end
  end

  def save_invalid_in(tenant_id, values)
    in_tenant(tenant_id) { described_class.new(values).save!(validate: false) }
  end

  def invalid_attributes(overrides = {})
    {
      kind: "access",
      token_digest: SecureRandom.hex(32),
      expires_at: 15.minutes.from_now,
      scopes: []
    }.merge(overrides)
  end

  def stored_row(token, tenant_id)
    sql = "SELECT * FROM core_tokens WHERE id = #{described_class.connection.quote(token.id)}"

    in_tenant(tenant_id) { described_class.connection.select_one(sql) }
  end

  def use_in(tenant_id, token)
    used = in_tenant(tenant_id) { token.record_use! }
    [ used, in_tenant(tenant_id) { token.reload.last_used_at } ]
  end

  it "connects as the runtime role" do
    expect(described_class.connection.select_value("SELECT current_user")).to eq("monova_app")
  end

  it "fills tenant_id from the transaction's tenant" do
    token = issue_in(tenant.id)

    reloaded = in_tenant(tenant.id) { token.reload }

    expect(reloaded.tenant_id).to eq(tenant.id)
  end

  it "is invisible inside another tenant" do
    token = issue_in(tenant.id)

    found = in_tenant(other_tenant.id) { described_class.find_by(id: token.id) }

    expect(found).to be_nil
  end

  it "is invisible without a tenant" do
    token = issue_in(tenant.id)

    expect(described_class.find_by(id: token.id)).to be_nil
  end

  it "refuses a duplicate digest at the database" do
    existing = issue_in(tenant.id)
    duplicate = described_class.new(existing.attributes.except("id", "tenant_id"))

    expect { in_tenant(tenant.id) { duplicate.save!(validate: false) } }
      .to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "stores no column with the plain token" do
    token = issue_in(tenant.id)

    expect(stored_row(token, tenant.id).values).not_to include(token.plain_token)
  end

  it "stores only the digest of the token" do
    token = issue_in(tenant.id)

    expect(stored_row(token, tenant.id)["token_digest"])
      .to eq(Monova::Core::OpaqueToken.digest(token.plain_token))
  end

  it "gives a user's access token 15 minutes" do
    travel_to(Time.zone.parse("2026-12-03 12:00")) do
      token = issue_in(tenant.id)

      expect(token.expires_at).to eq(15.minutes.from_now)
    end
  end

  it "gives a refresh token 30 days" do
    travel_to(Time.zone.parse("2026-12-03 12:00")) do
      token = issue_in(tenant.id, kind: "refresh")

      expect(token.expires_at).to eq(30.days.from_now)
    end
  end

  it "gives a machine client's access token 1 hour" do
    travel_to(Time.zone.parse("2026-12-03 12:00")) do
      token = issue_for_machine_client_in(tenant.id)

      expect(token.expires_at).to eq(1.hour.from_now)
    end
  end

  it "is active while it is neither revoked nor expired" do
    expect(issue_in(tenant.id)).to be_active
  end

  it "is not active once expired" do
    token = issue_in(tenant.id, expires_at: 1.second.ago)

    expect(token).not_to be_active
  end

  it "is not active once revoked" do
    token = issue_in(tenant.id)

    in_tenant(tenant.id) { token.revoke! }

    expect(token).not_to be_active
  end

  # rubocop:disable RSpec/ExampleLength -- the two frozen instants and the
  # reads between them are one case.
  it "writes last_used_at at most once a minute", :aggregate_failures do
    token = issue_in(tenant.id)
    first = nil

    travel_to(Time.zone.parse("2026-12-03 12:00")) do
      first = use_in(tenant.id, token)
      expect(first.first).to be(true)
      expect(use_in(tenant.id, token)).to eq([ false, first.last ])
    end

    travel_to(Time.zone.parse("2026-12-03 12:02")) do
      expect(use_in(tenant.id, token)).to eq([ true, first.last + 2.minutes ])
    end
  end
  # rubocop:enable RSpec/ExampleLength

  it "does not report success for record_use! outside a tenant" do
    token = issue_in(tenant.id)

    expect { token.record_use! }
      .to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)
  end

  it "marks a looked-up token read-only" do
    token = issue_in(tenant.id)

    found = described_class.find_by_presented_token(token.plain_token)

    expect(found).to be_readonly
  end

  it "refuses to write a looked-up token outside its tenant" do
    token = issue_in(tenant.id)
    looked_up = described_class.find_by_presented_token(token.plain_token)

    expect { looked_up.record_use! }
      .to raise_error(ActiveRecord::ReadOnlyRecord, /readonly/)
  end

  it "stores last_used_at for record_use! inside the token's tenant" do
    token = issue_in(tenant.id)
    looked_up = described_class.find_by_presented_token(token.plain_token)

    looked_up.with_tenant(&:record_use!)

    expect(stored_row(token, tenant.id)["last_used_at"]).not_to be_nil
  end

  it "raises for revoke! outside the token's tenant and leaves the row unchanged",
    :aggregate_failures do
    token = issue_in(tenant.id)
    before = stored_row(token, tenant.id)

    expect { token.revoke! }
      .to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)

    expect(stored_row(token, tenant.id)).to eq(before)
  end

  it "stores revoked_at for revoke! on a looked-up token inside its tenant" do
    token = issue_in(tenant.id)
    looked_up = described_class.find_by_presented_token(token.plain_token)

    looked_up.with_tenant(&:revoke!)

    expect(stored_row(token, tenant.id)["revoked_at"]).not_to be_nil
  end

  it "refuses both principals at the database" do
    values = invalid_attributes(user_id: user.id, machine_client_id: machine_client.id,
      client_app_id: client_app_id, family_id: family_id)

    expect { save_invalid_in(tenant.id, values) }
      .to raise_error(ActiveRecord::StatementInvalid, /core_tokens_exactly_one_principal/)
  end

  it "refuses no principal at the database" do
    values = invalid_attributes

    expect { save_invalid_in(tenant.id, values) }
      .to raise_error(ActiveRecord::StatementInvalid, /core_tokens_exactly_one_principal/)
  end

  it "refuses a refresh token for a machine client at the database" do
    values = invalid_attributes(kind: "refresh", machine_client_id: machine_client.id)

    expect { save_invalid_in(tenant.id, values) }
      .to raise_error(ActiveRecord::StatementInvalid, /core_tokens_refresh_is_user/)
  end

  it "refuses a user token without a client app at the database" do
    values = invalid_attributes(user_id: user.id, family_id: family_id)

    expect { save_invalid_in(tenant.id, values) }
      .to raise_error(ActiveRecord::StatementInvalid, /core_tokens_user_details/)
  end

  it "refuses a user token without a family at the database" do
    values = invalid_attributes(user_id: user.id, client_app_id: client_app_id)

    expect { save_invalid_in(tenant.id, values) }
      .to raise_error(ActiveRecord::StatementInvalid, /core_tokens_user_details/)
  end

  it "refuses a machine client token carrying client details at the database" do
    values = invalid_attributes(machine_client_id: machine_client.id,
      client_app_id: client_app_id, family_id: family_id)

    expect { save_invalid_in(tenant.id, values) }
      .to raise_error(ActiveRecord::StatementInvalid, /core_tokens_machine_client_details/)
  end

  # AUTH-03, DATA-07: no access token lives longer than 24 hours, whoever
  # issues it. Refresh tokens are not limited by the cap.
  it "reports a user's access token that lives longer than 24 hours" do
    token = build_in(tenant.id, invalid_attributes(user_id: user.id,
      client_app_id: client_app_id, family_id: family_id,
      expires_at: 24.hours.from_now + 1.second))

    expect(token.errors[:expires_at])
      .to include("cannot be more than 24 hours after it is created")
  end

  it "reports a machine client's access token that lives longer than 24 hours" do
    token = build_in(tenant.id, invalid_attributes(machine_client_id: machine_client.id,
      expires_at: 24.hours.from_now + 1.second))

    expect(token.errors[:expires_at])
      .to include("cannot be more than 24 hours after it is created")
  end

  it "refuses a user's access token longer than 24 hours at the database" do
    values = invalid_attributes(user_id: user.id, client_app_id: client_app_id,
      family_id: family_id, expires_at: 24.hours.from_now + 1.second)

    expect { save_invalid_in(tenant.id, values) }
      .to raise_error(ActiveRecord::StatementInvalid, /core_tokens_access_lifetime/)
  end

  it "refuses a machine client's access token longer than 24 hours at the database" do
    values = invalid_attributes(machine_client_id: machine_client.id,
      expires_at: 24.hours.from_now + 1.second)

    expect { save_invalid_in(tenant.id, values) }
      .to raise_error(ActiveRecord::StatementInvalid, /core_tokens_access_lifetime/)
  end

  it "saves an access token at exactly 24 hours", :aggregate_failures do
    travel_to(Time.zone.parse("2026-12-03 12:00")) do
      token = issue_in(tenant.id, expires_at: 24.hours.from_now)

      expect(token).to be_persisted
      expect(token.expires_at).to eq(24.hours.from_now)
    end
  end

  it "saves a refresh token with its default 30-day expiry", :aggregate_failures do
    travel_to(Time.zone.parse("2026-12-03 12:00")) do
      token = issue_in(tenant.id, kind: "refresh")

      expect(token).to be_persisted
      expect(token.expires_at).to eq(30.days.from_now)
    end
  end

  it "reports an unknown kind on the record" do
    token = build_in(tenant.id, invalid_attributes(kind: "session"))

    expect(token.errors[:kind]).to include("is not included in the list")
  end

  it "reports both principals on the record" do
    token = build_in(tenant.id, invalid_attributes(user_id: user.id,
      machine_client_id: machine_client.id, client_app_id: client_app_id, family_id: family_id))

    expect(token.errors[:base]).to include("exactly one of user and machine client must be set")
  end

  it "reports a refresh token for a machine client" do
    token = build_in(tenant.id, invalid_attributes(kind: "refresh", machine_client_id: machine_client.id))

    expect(token.errors[:machine_client_id]).to include("cannot hold a refresh token")
  end

  it "reports a user token without its client details", :aggregate_failures do
    token = build_in(tenant.id, invalid_attributes(user_id: user.id))

    expect(token.errors[:client_app_id]).to include("can't be blank")
    expect(token.errors[:family_id]).to include("can't be blank")
  end

  it "reports a machine client token carrying client details" do
    token = build_in(tenant.id,
      invalid_attributes(machine_client_id: machine_client.id, client_app_id: client_app_id))

    expect(token.errors[:client_app_id]).to include("must be blank for a machine client")
  end

  # AUTH-13, DATA-07: a machine client's token never holds a scope that
  # manages tokens, memberships or machine clients. A user's token is not
  # limited by it.
  %w[
    core:tokens:read
    core:tokens:write
    core:memberships:read
    core:memberships:write
    core:machine_clients:read
    core:machine_clients:write
  ].each do |scope|
    it "reports the #{scope} scope on a machine client's token" do
      token = build_in(tenant.id, invalid_attributes(machine_client_id: machine_client.id,
        scopes: [ scope ]))

      expect(token.errors[:scopes]).to include("cannot include #{scope}")
    end

    it "refuses the #{scope} scope on a machine client's token at the database" do
      values = invalid_attributes(machine_client_id: machine_client.id, scopes: [ scope ])

      expect { save_invalid_in(tenant.id, values) }
        .to raise_error(ActiveRecord::StatementInvalid,
          /core_tokens_machine_client_forbidden_scopes/)
    end
  end

  it "saves a machine client's token with an allowed scope", :aggregate_failures do
    token = issue_for_machine_client_in(tenant.id, scopes: [ "billing:invoices:read" ])

    expect(token).to be_persisted
    expect(token.scopes).to eq([ "billing:invoices:read" ])
  end

  it "saves a user's token with a scope that only a machine client is refused",
    :aggregate_failures do
    token = issue_in(tenant.id, scopes: [ "core:tokens:read" ])

    expect(token).to be_persisted
    expect(token.scopes).to eq([ "core:tokens:read" ])
  end
end
