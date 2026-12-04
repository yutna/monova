# frozen_string_literal: true

# AUTH-03, DATA-05, DATA-07: an access token may not live longer than 24
# hours, whoever issues it. Adding a check constraint over every existing row
# blocks reads and writes, so this migration adds it NOT VALID and a later
# migration validates it. Refresh tokens are not limited.
#
# The migration lists its own values instead of reading a model constant
# (#236).
class AddCoreTokensAccessLifetime < ActiveRecord::Migration[8.1]
  def change
    add_check_constraint :core_tokens, access_lifetime_expression,
      name: "core_tokens_access_lifetime", validate: false
  end

  private

  def access_lifetime_expression
    "kind <> 'access' OR expires_at <= created_at + interval '24 hours'"
  end
end
