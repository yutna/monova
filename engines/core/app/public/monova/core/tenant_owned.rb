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
