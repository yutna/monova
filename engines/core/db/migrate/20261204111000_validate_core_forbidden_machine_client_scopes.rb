# frozen_string_literal: true

# AUTH-13, DATA-05, DATA-07: validates the constraints that the previous
# migration added NOT VALID. They run in their own transactions, so no
# AccessExclusive lock is held while every row is checked. The down drops each
# constraint and puts back the NOT VALID one the previous migration left.
class ValidateCoreForbiddenMachineClientScopes < ActiveRecord::Migration[8.1]
  MACHINE_CLIENT_CONSTRAINT = "core_machine_clients_forbidden_scopes"
  TOKEN_CONSTRAINT = "core_tokens_machine_client_forbidden_scopes"

  def up
    validate_check_constraint :core_machine_clients, name: MACHINE_CLIENT_CONSTRAINT
    validate_check_constraint :core_tokens, name: TOKEN_CONSTRAINT
  end

  def down
    remove_check_constraint :core_machine_clients, name: MACHINE_CLIENT_CONSTRAINT
    add_check_constraint :core_machine_clients, machine_client_expression,
      name: MACHINE_CLIENT_CONSTRAINT, validate: false
    remove_check_constraint :core_tokens, name: TOKEN_CONSTRAINT
    add_check_constraint :core_tokens, token_expression,
      name: TOKEN_CONSTRAINT, validate: false
  end

  private

  # AUTH-13: the migration lists its own values instead of reading a model
  # constant (#236).
  def forbidden_scopes
    "ARRAY['core:tokens:read', 'core:tokens:write', " \
      "'core:memberships:read', 'core:memberships:write', " \
      "'core:machine_clients:read', 'core:machine_clients:write']::text[]"
  end

  def machine_client_expression
    "NOT (scopes && #{forbidden_scopes})"
  end

  def token_expression
    "machine_client_id IS NULL OR NOT (scopes && #{forbidden_scopes})"
  end
end
