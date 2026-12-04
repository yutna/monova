# frozen_string_literal: true

# AUTH-05, AUTH-07, AUTH-09, DATA-03, DATA-07: core_memberships is a
# tenant-owned table. core's helper fills tenant_id from the transaction's
# tenant and adds the forced AUTH-09 policy; the unique index and the check
# constraints hold the invariants the model mirrors in its validations.
class CreateCoreMemberships < ActiveRecord::Migration[8.1]
  def change
    create_table :core_memberships do |t|
      t.tenant_id
      t.uuid :user_id, null: false
      t.text :role, null: false
      t.text :status, null: false
      t.timestamps
      t.index [ :tenant_id, :user_id ], unique: true
      # AUTH-05: the values are literals so replaying this migration always
      # creates the constraints it created then; a spec keeps them equal to
      # the model's ROLES and STATUSES.
      t.check_constraint "role IN ('owner', 'admin', 'member')",
                         name: "core_memberships_role_allowed"
      t.check_constraint "status IN ('active', 'suspended')",
                         name: "core_memberships_status_allowed"
      t.foreign_key :core_users, column: :user_id
    end

    add_tenant_policy :core_memberships
  end
end
