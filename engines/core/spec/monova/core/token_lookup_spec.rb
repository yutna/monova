# frozen_string_literal: true

require "rails_helper"

# AUTH-04, AUTH-07, DATA-01, DATA-03: authentication finds a token by the
# value a client presents before it knows the tenant. The lookup runs through
# a SECURITY DEFINER function owned by monova_auth, while a plain SELECT by
# the runtime role still returns no row without a tenant.
RSpec.describe Monova::Core::Token do
  let(:tenant) { Monova::Core::Tenant.create!(name: "Acme") }
  let(:other_tenant) { Monova::Core::Tenant.create!(name: "Other") }
  let(:user) { create(:core_user) }

  def issue_in(tenant_id)
    Monova::Core::Tenancy.with_tenant(tenant_id) do
      Monova::Core::Token.issue(
        kind: "access",
        user: user,
        client_app_id: "monova_app",
        family_id: SecureRandom.uuid
      )
    end
  end

  def connection
    Monova::Core::Token.connection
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
      WHERE proc.oid = to_regprocedure('public.core_token_by_digest(text)')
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
      WHERE proc.oid = to_regprocedure('public.core_token_by_digest(text)')
    SQL
  end

  it "connects as the runtime role" do
    expect(connection.select_value("SELECT current_user")).to eq("monova_app")
  end

  it "finds tenant A's token by its plain value with no tenant set", :aggregate_failures do
    token = issue_in(tenant.id)
    issue_in(other_tenant.id)
    found = described_class.find_by_presented_token(token.plain_token)
    expect(no_tenant_set?).to be(true)
    expect(found.attributes.slice("id", "tenant_id")).to eq(token.attributes.slice("id", "tenant_id"))
  end

  it "returns nil for an unknown or non-string value", :aggregate_failures do
    issue_in(tenant.id)
    values = [ Monova::Core::OpaqueToken.generate(:access).value, nil, 123, "not a token" ]
    expect(values.map { |value| described_class.find_by_presented_token(value) }).to all(be_nil)
  end

  it "still returns no row for a plain SELECT with no tenant" do
    issue_in(tenant.id)

    expect(connection.select_all("SELECT * FROM core_tokens").to_a).to be_empty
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
