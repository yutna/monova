# frozen_string_literal: true

require "rails_helper"

# AUTH-05, AUTH-07, AUTH-09, DATA-03, DATA-07: a membership belongs to one
# tenant and one user. Row-level security keeps it in its tenant, the unique
# index keeps one membership per user and tenant, and the check constraints
# keep the role and status to the values the model validates.
RSpec.describe Monova::Core::Membership do
  let(:tenant) { Monova::Core::Tenant.create!(name: "Acme") }
  let(:other_tenant) { Monova::Core::Tenant.create!(name: "Other") }
  let(:user) { create(:core_user) }
  let(:attributes) { { user: user, role: "member", status: "active" } }

  def create_in(tenant_id, values = attributes)
    Monova::Core::Tenancy.with_tenant(tenant_id) { described_class.create!(values) }
  end

  def build_in(tenant_id, values = attributes)
    Monova::Core::Tenancy.with_tenant(tenant_id) do
      membership = described_class.new(values)
      membership.valid?
      membership
    end
  end

  it "connects as the runtime role" do
    expect(described_class.connection.select_value("SELECT current_user")).to eq("monova_app")
  end

  it "fills tenant_id from the transaction's tenant" do
    membership = create_in(tenant.id)

    reloaded = Monova::Core::Tenancy.with_tenant(tenant.id) { membership.reload }

    expect(reloaded.tenant_id).to eq(tenant.id)
  end

  it "is invisible inside another tenant" do
    membership = create_in(tenant.id)

    found = Monova::Core::Tenancy.with_tenant(other_tenant.id) do
      described_class.find_by(id: membership.id)
    end

    expect(found).to be_nil
  end

  it "is invisible without a tenant" do
    membership = create_in(tenant.id)

    expect(described_class.find_by(id: membership.id)).to be_nil
  end

  it "refuses tenant B's ID inside tenant A's transaction" do
    membership = described_class.new(attributes.merge(tenant_id: other_tenant.id))

    expect do
      Monova::Core::Tenancy.with_tenant(tenant.id) { membership.save! }
    end.to raise_error(ActiveRecord::StatementInvalid, /row-level security/)
  end

  it "refuses a second membership for the same user and tenant at the database" do
    create_in(tenant.id)
    duplicate = described_class.new(attributes)

    expect do
      Monova::Core::Tenancy.with_tenant(tenant.id) { duplicate.save!(validate: false) }
    end.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "refuses an unknown role at the database" do
    membership = described_class.new(attributes.merge(role: "superuser"))

    expect do
      Monova::Core::Tenancy.with_tenant(tenant.id) { membership.save!(validate: false) }
    end.to raise_error(ActiveRecord::StatementInvalid, /core_memberships_role_allowed/)
  end

  it "rejects a role outside the configured roles" do
    membership = build_in(tenant.id, attributes.merge(role: "superuser"))

    expect(membership.errors[:role]).to include("is not included in the list")
  end

  it "rejects a status outside active and suspended" do
    membership = build_in(tenant.id, attributes.merge(status: "deleted"))

    expect(membership.errors[:status]).to include("is not included in the list")
  end

  it "rejects a second membership for the same user in the same tenant under monova_app" do
    create_in(tenant.id)
    duplicate = build_in(tenant.id)

    expect(duplicate.errors[:user_id]).to include("has already been taken")
  end

  it "lets a user with a membership in tenant A get one in tenant B under monova_app" do
    create_in(tenant.id)
    membership = build_in(other_tenant.id)

    expect(membership.errors).to be_empty
  end

  # DATA-03, DATA-07: the migrator role has BYPASSRLS, as every `db:` task
  # does, so this context proves the validation names the tenant itself. The
  # examples run the model on a pool connected as that role and roll back its
  # transaction, so the runtime connection never holds the fixtures (TS-07).
  context "when connected as monova_migrator" do
    around do |example|
      described_class.establish_connection(migrator_configuration)
      described_class.connection.transaction do
        example.run
        raise ActiveRecord::Rollback
      end
    ensure
      # Drop the migrator pool and fall back to the runtime pool, which is
      # still in its fixture transaction.
      described_class.remove_connection
    end

    it "connects as a role that bypasses row-level security", :aggregate_failures do
      expect(migrator.select_value("SELECT current_user")).to eq("monova_migrator")
      expect(migrator.select_value("SELECT rolbypassrls FROM pg_roles WHERE rolname = current_user")).to be(true)
    end

    def migrator
      described_class.connection
    end

    def user_id
      @user_id ||= create_migrator_user
    end

    def first_tenant_id
      @first_tenant_id ||= create_migrator_tenant("First")
    end

    def migrator_configuration
      ActiveRecord::Base.connection_db_config.configuration_hash.merge(
        username: "monova_migrator",
        password: ENV.fetch("MONOVA_MIGRATOR_PASSWORD", "monova_migrator")
      )
    end

    def create_migrator_tenant(name)
      migrator.select_value(<<~SQL.squish)
        INSERT INTO core_tenants (name, created_at, updated_at)
        VALUES (#{migrator.quote(name)}, now(), now())
        RETURNING id
      SQL
    end

    def create_migrator_user
      migrator.select_value(<<~SQL.squish)
        INSERT INTO core_users (email, email_digest, password_digest, created_at, updated_at)
        VALUES ('migrator@example.com', 'migrator-email-digest', 'migrator-password-digest', now(), now())
        RETURNING id
      SQL
    end

    def use_tenant(tenant_id)
      migrator.exec_query(
        "SELECT set_config('app.tenant_id', $1, true)",
        "Tenancy",
        [ ActiveRecord::Relation::QueryAttribute.new("tenant_id", tenant_id, ActiveRecord::Type::String.new) ]
      )
    end

    def create_migrator_membership(tenant_id, user_id)
      use_tenant(tenant_id)
      described_class.create!(
        user: Monova::Core::User.new(id: user_id), role: "member", status: "active"
      )
    end

    def build_migrator_membership(tenant_id, user_id)
      use_tenant(tenant_id)
      described_class.new(
        user: Monova::Core::User.new(id: user_id), role: "member", status: "active"
      ).tap(&:valid?)
    end

    it "lets a user with a membership in tenant A get a membership in tenant B under monova_migrator" do
      other_tenant_id = create_migrator_tenant("Second")
      create_migrator_membership(first_tenant_id, user_id)

      membership = build_migrator_membership(other_tenant_id, user_id)

      expect(membership.errors).to be_empty
    end

    it "rejects a second membership for the same user in the same tenant under monova_migrator" do
      create_migrator_membership(first_tenant_id, user_id)
      duplicate = build_migrator_membership(first_tenant_id, user_id)

      expect(duplicate.errors[:user_id]).to include("has already been taken")
    end
  end

  # AUTH-05, DATA-07: the migration writes its own values, so a change to one
  # side alone would let the database and the model disagree. Reading the
  # constraints from the catalog catches the drift on either side.
  describe "database check constraints" do
    def constraint_values(name)
      definition = described_class.connection.select_value(<<~SQL)
        SELECT pg_get_constraintdef(oid)
        FROM pg_constraint
        WHERE conrelid = 'core_memberships'::regclass
          AND conname = #{described_class.connection.quote(name)}
      SQL

      expect(definition).not_to be_nil
      definition.scan(/'([^']+)'/).flatten
    end

    it "lists the model's roles in the role constraint" do
      expect(constraint_values("core_memberships_role_allowed"))
        .to match_array(described_class::ROLES)
    end

    it "lists the model's statuses in the status constraint" do
      expect(constraint_values("core_memberships_status_allowed"))
        .to match_array(described_class::STATUSES)
    end
  end
end
