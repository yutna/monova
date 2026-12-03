# frozen_string_literal: true

# AUTH-07, DATA-01, DATA-02, DATA-03: authentication finds a machine client by
# its public client ID before it knows the tenant. The function runs as
# monova_auth, which may read core_machine_clients only through one extra
# SELECT policy. The migrator hands the function over and keeps EXECUTE from
# PUBLIC, so the runtime role still reads no tenant-owned row without a tenant.
class AddCoreMachineClientLookupFunction < ActiveRecord::Migration[8.1]
  FUNCTION = "public.core_machine_client_by_client_id(text)"

  def up
    safety_assured do
      execute <<~SQL
        CREATE FUNCTION public.core_machine_client_by_client_id(presented_client_id text)
        RETURNS TABLE (
          id uuid,
          tenant_id uuid,
          client_id text,
          name text,
          secret_digest text,
          previous_secret_digest text,
          previous_secret_expires_at timestamp with time zone,
          scopes text[],
          revoked_at timestamp with time zone
        )
        LANGUAGE sql
        SECURITY DEFINER
        SET search_path = ''
        AS $$
          SELECT machine_clients.id,
                 machine_clients.tenant_id,
                 machine_clients.client_id,
                 machine_clients.name,
                 machine_clients.secret_digest,
                 machine_clients.previous_secret_digest,
                 machine_clients.previous_secret_expires_at,
                 machine_clients.scopes,
                 machine_clients.revoked_at
          FROM public.core_machine_clients AS machine_clients
          WHERE machine_clients.client_id = presented_client_id
        $$
      SQL

      # AUTH-07: the authentication role reads every tenant's machine client
      # only through this one SELECT policy; the AUTH-09 policy still binds
      # every other role, including the runtime role.
      execute <<~SQL
        CREATE POLICY auth_lookup ON public.core_machine_clients
          FOR SELECT
          TO monova_auth
          USING (true)
      SQL

      execute "GRANT SELECT ON public.core_machine_clients TO monova_auth"
      execute "ALTER FUNCTION #{FUNCTION} OWNER TO monova_auth"
      execute "REVOKE ALL ON FUNCTION #{FUNCTION} FROM PUBLIC"
      execute "GRANT EXECUTE ON FUNCTION #{FUNCTION} TO monova_app"
    end
  end

  def down
    safety_assured do
      execute "REVOKE ALL ON FUNCTION #{FUNCTION} FROM monova_app"
      execute "DROP FUNCTION #{FUNCTION}"
      execute "DROP POLICY auth_lookup ON public.core_machine_clients"
      execute "REVOKE SELECT ON public.core_machine_clients FROM monova_auth"
    end
  end
end
