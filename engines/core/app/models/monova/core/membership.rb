# frozen_string_literal: true

module Monova
  module Core
    # AUTH-05, AUTH-07, DATA-03, DATA-07: a membership is a user's role in
    # one tenant. Row-level security keeps it in its tenant, so the model
    # includes TenantOwned instead of naming a tenant; its validations mirror
    # the table's check constraints and its unique index.
    class Membership < ApplicationRecord
      include TenantOwned

      # AUTH-05, DATA-07: the roles and statuses the table's check
      # constraints allow, declared as enums whose stored value equals its
      # API value. The validation makes an unknown value a field error
      # instead of an exception. The roles are configuration in core, not
      # rows a tenant edits.
      enum :role, { owner: "owner", admin: "admin", member: "member" }, validate: true
      enum :status, { active: "active", suspended: "suspended" }, validate: true

      # The check-constraint spec compares these with the table's constraints.
      ROLES = roles.keys.freeze
      STATUSES = statuses.keys.freeze

      belongs_to :user

      validates :role, presence: true
      validates :status, presence: true
      # DATA-03, DATA-07: the unique index on tenant_id and user_id decides;
      # the validation names the transaction's tenant so it also holds under
      # a BYPASSRLS role such as monova_migrator.
      validates_uniqueness_within_tenant :user_id
    end
  end
end
