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
    end
  end
end
