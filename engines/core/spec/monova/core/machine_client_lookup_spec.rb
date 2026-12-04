# frozen_string_literal: true

require "rails_helper"

# AUTH-07, DATA-01, DATA-03: authentication finds a machine client by its
# public client ID before it knows the tenant. The lookup runs through a
# SECURITY DEFINER function owned by monova_auth, while a plain SELECT by
# the runtime role still returns no row without a tenant.
RSpec.describe Monova::Core::MachineClient do
  let(:tenant) { Monova::Core::Tenant.create!(name: "Acme") }
  let(:other_tenant) { Monova::Core::Tenant.create!(name: "Other") }

  def create_in(tenant_id)
    Monova::Core::Tenancy.with_tenant(tenant_id) { described_class.create!(name: "Billing sync") }
  end

  def connection
    described_class.connection
  end

  def no_tenant_set?
    connection.select_value("SELECT current_setting('app.tenant_id', true)").blank?
  end

  def function_row
    connection.select_one(<<~SQL)
      SELECT pg_get_userbyid(proc.proowner) AS owner,
             proc.prosecdef,
             'search_path=""' = ANY(proc.proconfig) AS fixed_search_path
      FROM pg_proc proc
      WHERE proc.oid = to_regprocedure('public.core_machine_client_by_client_id(text)')
    SQL
  end

  def public_can_execute?
    connection.select_value(<<~SQL)
      SELECT proc.proacl IS NULL OR EXISTS (
        SELECT 1
        FROM aclexplode(proc.proacl) acl
        WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
      )
      FROM pg_proc proc
      WHERE proc.oid = to_regprocedure('public.core_machine_client_by_client_id(text)')
    SQL
  end

  it "connects as the runtime role" do
    expect(connection.select_value("SELECT current_user")).to eq("monova_app")
  end

  it "finds tenant A's client by its client ID with no tenant set", :aggregate_failures do
    machine_client = create_in(tenant.id)
    create_in(other_tenant.id)
    found = described_class.find_by_presented_client_id(machine_client.client_id)
    expect(no_tenant_set?).to be(true)
    expect(found).to have_attributes(id: machine_client.id, tenant_id: machine_client.tenant_id)
  end

  it "returns nil for an unknown client ID" do
    create_in(tenant.id)

    expect(described_class.find_by_presented_client_id("not a client")).to be_nil
  end

  it "returns nil for a non-string client ID" do
    expect(described_class.find_by_presented_client_id(123)).to be_nil
  end

  it "returns nil for a client ID with a NUL byte" do
    expect(described_class.find_by_presented_client_id("monova_mc_\0")).to be_nil
  end

  it "returns nil for a client ID that is invalid UTF-8", :aggregate_failures do
    value = "monova_mc_a\xFF"
    expect(value).not_to be_valid_encoding
    expect(described_class.find_by_presented_client_id(value)).to be_nil
  end

  it "returns nil for a non-UTF-8 binary client ID" do
    value = "monova_mc_a\xFF".dup.force_encoding(Encoding::ASCII_8BIT)

    expect(described_class.find_by_presented_client_id(value)).to be_nil
  end

  it "still returns no row for a plain SELECT with no tenant" do
    create_in(tenant.id)

    expect(connection.select_all("SELECT * FROM core_machine_clients").to_a).to be_empty
  end

  it "is owned by monova_auth, SECURITY DEFINER with a fixed search_path", :aggregate_failures do
    row = function_row
    expect(row["owner"]).to eq("monova_auth")
    expect(row["prosecdef"]).to be(true)
    expect(row["fixed_search_path"]).to be(true)
  end

  it "does not let PUBLIC execute it" do
    expect(public_can_execute?).to be(false)
  end
end
