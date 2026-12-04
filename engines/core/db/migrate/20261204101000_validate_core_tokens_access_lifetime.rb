# frozen_string_literal: true

# AUTH-03, DATA-05, DATA-07: validates the access-lifetime constraint that
# the previous migration added NOT VALID. It runs in its own transaction, so
# no AccessExclusive lock is held while every row is checked. The down drops
# it and puts back the NOT VALID constraint the previous migration left.
class ValidateCoreTokensAccessLifetime < ActiveRecord::Migration[8.1]
  CONSTRAINT = "core_tokens_access_lifetime"
  EXPRESSION = "kind <> 'access' OR expires_at <= created_at + interval '24 hours'"

  def up
    validate_check_constraint :core_tokens, name: CONSTRAINT
  end

  def down
    remove_check_constraint :core_tokens, name: CONSTRAINT
    add_check_constraint :core_tokens, EXPRESSION, name: CONSTRAINT, validate: false
  end
end
