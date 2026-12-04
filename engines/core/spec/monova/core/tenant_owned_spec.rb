# frozen_string_literal: true

require "rails_helper"

module TenantOwnedProbe
  # A model with no table: it proves only what the concern declares.
  class Record < ActiveRecord::Base
    self.abstract_class = true
    include Monova::Core::TenantOwned
  end
end

# DATA-03: a tenant-owned model marks tenant_id read-only and declares no
# default_scope. Row-level security filters rows, so a default_scope would
# hide a policy failure behind application code. A write the database applies
# to no row, such as one outside the record's tenant, raises instead of
# reporting success.
RSpec.describe Monova::Core::TenantOwned do
  let(:model) { TenantOwnedProbe::Record }
  let(:tenant) { Monova::Core::Tenant.create!(name: "Acme") }
  let(:other_tenant) { Monova::Core::Tenant.create!(name: "Other") }
  let(:user) { create(:core_user) }

  def in_tenant(tenant_id, &block)
    Monova::Core::Tenancy.with_tenant(tenant_id, &block)
  end

  def create_membership(tenant_id = tenant.id)
    in_tenant(tenant_id) do
      Monova::Core::Membership.create!(user: user, role: "member", status: "active")
    end
  end

  def stored_row(membership, tenant_id = tenant.id)
    connection = Monova::Core::Membership.connection
    sql = "SELECT * FROM core_memberships WHERE id = #{connection.quote(membership.id)}"

    in_tenant(tenant_id) { connection.select_one(sql) }
  end

  it "marks tenant_id read-only" do
    expect(model.readonly_attributes).to include("tenant_id")
  end

  it "declares no default_scope" do
    expect(model.default_scopes).to be_empty
  end

  it "raises for update! outside any tenant and leaves the row unchanged",
    :aggregate_failures do
    membership = create_membership
    before = stored_row(membership)

    expect { membership.update!(status: "suspended") }
      .to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)

    expect(stored_row(membership)).to eq(before)
  end

  it "raises for update! inside another tenant's transaction and leaves the row unchanged",
    :aggregate_failures do
    membership = create_membership
    before = stored_row(membership)

    expect { in_tenant(other_tenant.id) { membership.update!(status: "suspended") } }
      .to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)

    expect(stored_row(membership)).to eq(before)
  end

  it "raises for destroy! outside any tenant and keeps the row", :aggregate_failures do
    membership = create_membership

    expect { membership.destroy! }
      .to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)

    expect(stored_row(membership)).not_to be_nil
  end

  it "raises for destroy! inside another tenant's transaction and keeps the row",
    :aggregate_failures do
    membership = create_membership

    expect do
      in_tenant(other_tenant.id) { membership.destroy! }
    end.to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)

    expect(stored_row(membership)).not_to be_nil
  end

  it "raises for save, save!, update and destroy as well", :aggregate_failures do
    expect_plain_writes_outside_tenant_to_fail
  end

  def expect_plain_writes_outside_tenant_to_fail
    membership = create_membership
    membership.status = "suspended"

    expect { membership.save }.to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)
    expect { membership.save! }.to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)
    expect { membership.update(status: "suspended") }
      .to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)
    expect { membership.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord, /outside its tenant/)
    expect(stored_row(membership)).not_to be_nil
  end

  it "updates and destroys inside the record's own tenant", :aggregate_failures do
    membership = create_membership

    in_tenant(tenant.id) { membership.update!(status: "suspended") }

    expect(stored_row(membership)["status"]).to eq("suspended")

    in_tenant(tenant.id) { membership.destroy! }

    expect(stored_row(membership)).to be_nil
  end

  # DATA-03: the migrator role has BYPASSRLS, as every `db:` task does. An
  # update with no tenant set still reaches the row, so the check is on the
  # write's result and not a new precondition. The examples roll back their
  # transaction, so the runtime connection never holds the rows (TS-07).
  context "when connected as monova_migrator" do
    around do |example|
      Monova::Core::Membership.establish_connection(migrator_configuration)
      migrator.transaction do
        example.run
        raise ActiveRecord::Rollback
      end
    ensure
      Monova::Core::Membership.remove_connection
    end

    it "connects as a role that bypasses row-level security" do
      expect(migrator.select_value("SELECT current_user")).to eq("monova_migrator")
    end

    it "lets update! with no tenant set succeed and change the stored row",
      :aggregate_failures do
      membership = migrator_membership

      expect { membership.update!(status: "suspended") }.not_to raise_error

      expect(migrator_membership_status(membership.id)).to eq("suspended")
    end

    def migrator
      Monova::Core::Membership.connection
    end

    def migrator_configuration
      ActiveRecord::Base.connection_db_config.configuration_hash.merge(
        username: "monova_migrator",
        password: ENV.fetch("MONOVA_MIGRATOR_PASSWORD", "monova_migrator")
      )
    end

    def migrator_membership
      values = {
        tenant_id: migrator.select_value(insert_tenant_sql),
        user_id: migrator.select_value(insert_user_sql)
      }
      id = migrator.select_value(insert_membership_sql(values))

      Monova::Core::Membership.find(id)
    end

    def migrator_membership_status(id)
      migrator.select_value("SELECT status FROM core_memberships WHERE id = #{migrator.quote(id)}")
    end

    def insert_tenant_sql
      <<~SQL.squish
        INSERT INTO core_tenants (name, created_at, updated_at)
        VALUES ('Migrator tenant', now(), now())
        RETURNING id
      SQL
    end

    def insert_user_sql
      <<~SQL.squish
        INSERT INTO core_users (email, email_digest, password_digest, created_at, updated_at)
        VALUES ('tenant-owned@example.com', 'tenant-owned-digest', 'tenant-owned-password', now(), now())
        RETURNING id
      SQL
    end

    def insert_membership_sql(values)
      <<~SQL.squish
        INSERT INTO core_memberships (tenant_id, user_id, role, status, created_at, updated_at)
        VALUES (#{migrator.quote(values[:tenant_id])}, #{migrator.quote(values[:user_id])},
          'member', 'active', now(), now())
        RETURNING id
      SQL
    end
  end
end
