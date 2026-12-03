# frozen_string_literal: true

# AUTH-02, AUTH-13, DATA-03, DATA-07: core_machine_clients is a
# tenant-owned table. core's helper fills tenant_id from the transaction's
# tenant and adds the forced AUTH-09 policy; the unique index and the check
# constraint hold the invariants the model mirrors in its validations.
class CreateCoreMachineClients < ActiveRecord::Migration[8.1]
  def change
    create_table :core_machine_clients do |t|
      t.tenant_id
      t.text :client_id, null: false
      t.text :name, null: false
      t.text :secret_digest, null: false
      t.text :previous_secret_digest
      t.datetime :previous_secret_expires_at
      t.text :scopes, array: true, null: false, default: []
      t.uuid :owner_membership_id
      t.datetime :revoked_at
      t.timestamps
      t.index :client_id, unique: true
      t.check_constraint previous_secret_pair_expression,
        name: "core_machine_clients_previous_secret_pair"
      t.foreign_key :core_memberships,
        column: :owner_membership_id,
        on_delete: :nullify
    end

    add_tenant_policy :core_machine_clients
  end

  private

  # AUTH-02: a rotation either keeps the previous digest with an expiry or
  # keeps no overlap at all, never one without the other.
  def previous_secret_pair_expression
    "(previous_secret_digest IS NULL) = (previous_secret_expires_at IS NULL)"
  end
end
