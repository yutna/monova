# frozen_string_literal: true

# AUTH-13, DATA-05, DATA-07: a machine client and its tokens never hold the
# scopes that manage tokens, memberships or machine clients. Adding a check
# constraint over every existing row blocks writes, so this migration adds
# both constraints NOT VALID and a later migration validates them.
#
# The migration lists its own values instead of reading a model constant
# (#236).
class AddCoreForbiddenMachineClientScopes < ActiveRecord::Migration[8.1]
  def change
    add_check_constraint :core_machine_clients, machine_client_expression,
      name: "core_machine_clients_forbidden_scopes", validate: false
    add_check_constraint :core_tokens, token_expression,
      name: "core_tokens_machine_client_forbidden_scopes", validate: false
  end

  private

  # AUTH-13: the six scopes #289 names.
  def forbidden_scopes
    "ARRAY['core:tokens:read', 'core:tokens:write', " \
      "'core:memberships:read', 'core:memberships:write', " \
      "'core:machine_clients:read', 'core:machine_clients:write']::text[]"
  end

  # AUTH-13: a machine client holds none of them.
  def machine_client_expression
    "NOT (scopes && #{forbidden_scopes})"
  end

  # AUTH-13: a machine client's token holds none of them; a user's token is
  # not limited by this constraint.
  def token_expression
    "machine_client_id IS NULL OR NOT (scopes && #{forbidden_scopes})"
  end
end
