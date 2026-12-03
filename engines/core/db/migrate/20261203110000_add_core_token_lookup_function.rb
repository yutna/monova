# frozen_string_literal: true

# AUTH-07, DATA-01, DATA-02, DATA-03: authentication finds a token by its
# digest before it knows the tenant. The function runs as monova_auth, which
# may read core_tokens only through one extra SELECT policy. The migrator
# hands the function over and keeps EXECUTE from PUBLIC, so the runtime role
# still reads no tenant-owned row without a tenant.
class AddCoreTokenLookupFunction < ActiveRecord::Migration[8.1]
  FUNCTION = "public.core_token_by_digest(text)"

  def up
    safety_assured do
      # DATA-01: the new owner needs CREATE on the schema before it can receive
      # the function. bin/db-roles applies the same grant to a loaded database.
      execute "GRANT CREATE ON SCHEMA public TO monova_auth"

      execute <<~SQL
        CREATE FUNCTION public.core_token_by_digest(digest text)
        RETURNS TABLE (
          id uuid,
          tenant_id uuid,
          kind text,
          user_id uuid,
          machine_client_id uuid,
          client_app_id text,
          family_id uuid,
          scopes text[],
          expires_at timestamp with time zone,
          revoked_at timestamp with time zone,
          last_used_at timestamp with time zone
        )
        LANGUAGE sql
        SECURITY DEFINER
        SET search_path = ''
        AS $$
          SELECT tokens.id,
                 tokens.tenant_id,
                 tokens.kind,
                 tokens.user_id,
                 tokens.machine_client_id,
                 tokens.client_app_id,
                 tokens.family_id,
                 tokens.scopes,
                 tokens.expires_at,
                 tokens.revoked_at,
                 tokens.last_used_at
          FROM public.core_tokens AS tokens
          WHERE tokens.token_digest = digest
        $$
      SQL

      # AUTH-07: the authentication role reads every tenant's token only
      # through this one SELECT policy; the AUTH-09 policy still binds every
      # other role, including the runtime role.
      execute <<~SQL
        CREATE POLICY auth_lookup ON public.core_tokens
          FOR SELECT
          TO monova_auth
          USING (true)
      SQL

      execute "GRANT SELECT ON public.core_tokens TO monova_auth"
      execute "ALTER FUNCTION #{FUNCTION} OWNER TO monova_auth"
      execute "REVOKE ALL ON FUNCTION #{FUNCTION} FROM PUBLIC"
      execute "GRANT EXECUTE ON FUNCTION #{FUNCTION} TO monova_app"
    end
  end

  def down
    safety_assured do
      execute "REVOKE ALL ON FUNCTION #{FUNCTION} FROM monova_app"
      execute "DROP FUNCTION #{FUNCTION}"
      execute "DROP POLICY auth_lookup ON public.core_tokens"
      execute "REVOKE SELECT ON public.core_tokens FROM monova_auth"
      execute "REVOKE CREATE ON SCHEMA public FROM monova_auth"
    end
  end
end
