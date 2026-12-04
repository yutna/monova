# frozen_string_literal: true

module Monova
  module Core
    # DOM-04: the entry point every command shares. A subclass defines only
    # `#call`; `.call` builds one instance and asks it to run the use case.
    # It handles no tenant of its own: the caller's unit of work owns the
    # transaction (DOM-05). Before `#call` runs it checks that the
    # connection has a tenant, and that a `tenant:` argument names that
    # tenant, so a command outside the tenancy helper fails instead of
    # finding no rows and reporting success.
    class Command
      def self.call(**kwargs)
        check_tenancy!(kwargs)
        new.call(**kwargs)
      end

      def self.check_tenancy!(kwargs)
        current = Tenancy.current_tenant_id
        raise Tenancy::NoTenant, "no tenant is set on the connection" if current.nil?

        return unless kwargs.key?(:tenant)

        tenant = kwargs[:tenant]
        return if tenant && tenant.id.to_s == current

        raise Tenancy::TenantConflict, "the transaction works for tenant #{current}"
      end
      private_class_method :check_tenancy!

      def call(...)
        raise NotImplementedError, "#{self.class} must define #call"
      end
    end
  end
end
