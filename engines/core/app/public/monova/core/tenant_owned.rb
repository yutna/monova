# frozen_string_literal: true

module Monova
  module Core
    # DATA-03: a tenant-owned model's tenant_id is filled by the database
    # default from the tenancy helper, never assigned by the model, and
    # the model declares no default_scope: row-level security filters
    # rows and policies narrow them further.
    module TenantOwned
      extend ActiveSupport::Concern

      included do
        attr_readonly :tenant_id
      end

      class_methods do
        # DATA-03, DATA-07: mirror a unique index that starts with tenant_id.
        # tenant_id is nil until the insert fills it from the transaction, so
        # `scope: :tenant_id` would query the wrong rows. This condition names
        # the transaction's tenant instead, so the validation gives the same
        # answer under monova_app (row-level security) and under a BYPASSRLS
        # role such as monova_migrator.
        def validates_uniqueness_within_tenant(*attributes, **options)
          validates(*attributes, uniqueness: options.merge(
            conditions: ->(record) do
              where(tenant_id: Tenancy.current_tenant_id(connection).presence || record.tenant_id)
            end
          ))
        end
      end

      # AUTH-07, AUTH-12: a pre-tenant lookup returns a partial record marked
      # read-only. Writes go through the full record reloaded inside the
      # record's own tenant:
      #
      #   looked_up.with_tenant { |token| token.record_use! }
      def with_tenant
        Tenancy.with_tenant(tenant_id) { yield self.class.find(id) }
      end

      private

      # DATA-03, AUTH-09: every update and destroy of a tenant-owned record
      # reaches the database through these two methods. Row-level security
      # filters out a write outside the record's tenant, so the database
      # applies it to no row; raising here keeps the caller from reporting
      # success for a write that did not happen. The check is on the write's
      # result, so a write the database applies under any role still
      # succeeds. `update_column` and `update_columns` use the class-level
      # update and bypass `_update_row`, so they are not covered.
      def _update_row(attribute_names, attempted_action = "update")
        check_tenant_owned_write(super)
      end

      def destroy_row
        check_tenant_owned_write(super)
      end

      def check_tenant_owned_write(affected_rows)
        return affected_rows unless affected_rows.zero?

        raise ActiveRecord::ReadOnlyRecord, "the record is read-only outside its tenant"
      end
    end
  end
end
