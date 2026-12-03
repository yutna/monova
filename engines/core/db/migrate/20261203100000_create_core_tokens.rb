# frozen_string_literal: true

# AUTH-01, AUTH-03, DATA-03, DATA-07: core_tokens is a tenant-owned table.
# core's helper fills tenant_id from the transaction's tenant and adds the
# forced AUTH-09 policy; the unique index, the tenant-first family index and
# the check constraints hold the invariants the model mirrors in its
# validations. A token is stored only as its digest.
class CreateCoreTokens < ActiveRecord::Migration[8.1]
  def change
    create_table :core_tokens do |t|
      t.tenant_id
      t.text :token_digest, null: false
      t.text :kind, null: false
      t.uuid :user_id
      t.uuid :machine_client_id
      t.text :client_app_id
      t.uuid :family_id
      t.text :scopes, array: true, null: false, default: []
      t.datetime :expires_at, null: false
      t.datetime :revoked_at
      t.datetime :last_used_at
      t.timestamps
      t.index :token_digest, unique: true
      t.index [ :tenant_id, :family_id ]
      t.check_constraint kind_expression, name: "core_tokens_kind_allowed"
      t.check_constraint exactly_one_principal_expression,
        name: "core_tokens_exactly_one_principal"
      t.check_constraint refresh_user_expression,
        name: "core_tokens_refresh_is_user"
      t.check_constraint user_details_expression,
        name: "core_tokens_user_details"
      t.check_constraint machine_client_details_expression,
        name: "core_tokens_machine_client_details"
      t.foreign_key :core_users, column: :user_id
      t.foreign_key :core_machine_clients, column: :machine_client_id
    end

    add_tenant_policy :core_tokens
  end

  private

  # AUTH-01: the kind names live in one place, the model's constant, so the
  # constraint and the model's validation list the same values.
  def kind_expression
    "kind IN (#{quoted_values(Monova::Core::Token::KINDS)})"
  end

  # AUTH-01: a token names exactly one principal, a user or a machine client.
  def exactly_one_principal_expression
    "num_nonnulls(user_id, machine_client_id) = 1"
  end

  # AUTH-01: a refresh token belongs to a user and never to a machine client.
  def refresh_user_expression
    "kind <> 'refresh' OR user_id IS NOT NULL"
  end

  # AUTH-01: a user's token carries its client app's ID and its family ID.
  def user_details_expression
    "user_id IS NULL OR (client_app_id IS NOT NULL AND family_id IS NOT NULL)"
  end

  # AUTH-01: a machine client's token carries neither a client app nor a
  # family.
  def machine_client_details_expression
    "machine_client_id IS NULL OR (client_app_id IS NULL AND family_id IS NULL)"
  end

  def quoted_values(values)
    values.map { |value| connection.quote(value) }.join(", ")
  end
end
