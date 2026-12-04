SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: core_machine_client_by_client_id(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.core_machine_client_by_client_id(presented_client_id text) RETURNS TABLE(id uuid, tenant_id uuid, secret_digest text, previous_secret_digest text, previous_secret_expires_at timestamp with time zone, scopes text[], revoked_at timestamp with time zone)
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT machine_clients.id,
         machine_clients.tenant_id,
         machine_clients.secret_digest,
         machine_clients.previous_secret_digest,
         machine_clients.previous_secret_expires_at,
         machine_clients.scopes,
         machine_clients.revoked_at
  FROM public.core_machine_clients AS machine_clients
  WHERE machine_clients.client_id = presented_client_id
$$;


--
-- Name: core_token_by_digest(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.core_token_by_digest(digest text) RETURNS TABLE(id uuid, tenant_id uuid, kind text, user_id uuid, machine_client_id uuid, client_app_id text, family_id uuid, scopes text[], expires_at timestamp with time zone, revoked_at timestamp with time zone, last_used_at timestamp with time zone)
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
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
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: ar_internal_metadata; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ar_internal_metadata (
    key character varying NOT NULL,
    value character varying,
    created_at timestamp(6) with time zone NOT NULL,
    updated_at timestamp(6) with time zone NOT NULL
);


--
-- Name: core_machine_clients; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_machine_clients (
    id uuid DEFAULT uuidv7() NOT NULL,
    tenant_id uuid DEFAULT (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid NOT NULL,
    client_id text NOT NULL,
    name text NOT NULL,
    secret_digest text NOT NULL,
    previous_secret_digest text,
    previous_secret_expires_at timestamp(6) with time zone,
    scopes text[] DEFAULT '{}'::text[] NOT NULL,
    owner_membership_id uuid,
    revoked_at timestamp(6) with time zone,
    created_at timestamp(6) with time zone NOT NULL,
    updated_at timestamp(6) with time zone NOT NULL,
    CONSTRAINT core_machine_clients_forbidden_scopes CHECK ((NOT (scopes && ARRAY['core:tokens:read'::text, 'core:tokens:write'::text, 'core:memberships:read'::text, 'core:memberships:write'::text, 'core:machine_clients:read'::text, 'core:machine_clients:write'::text]))),
    CONSTRAINT core_machine_clients_previous_secret_pair CHECK (((previous_secret_digest IS NULL) = (previous_secret_expires_at IS NULL)))
);

ALTER TABLE ONLY public.core_machine_clients FORCE ROW LEVEL SECURITY;


--
-- Name: core_memberships; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_memberships (
    id uuid DEFAULT uuidv7() NOT NULL,
    tenant_id uuid DEFAULT (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid NOT NULL,
    user_id uuid NOT NULL,
    role text NOT NULL,
    status text NOT NULL,
    created_at timestamp(6) with time zone NOT NULL,
    updated_at timestamp(6) with time zone NOT NULL,
    CONSTRAINT core_memberships_role_allowed CHECK ((role = ANY (ARRAY['owner'::text, 'admin'::text, 'member'::text]))),
    CONSTRAINT core_memberships_status_allowed CHECK ((status = ANY (ARRAY['active'::text, 'suspended'::text])))
);

ALTER TABLE ONLY public.core_memberships FORCE ROW LEVEL SECURITY;


--
-- Name: core_tenants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_tenants (
    id uuid DEFAULT uuidv7() NOT NULL,
    name text NOT NULL,
    created_at timestamp(6) with time zone NOT NULL,
    updated_at timestamp(6) with time zone NOT NULL,
    CONSTRAINT core_tenants_name_not_blank CHECK ((btrim(name) <> ''::text))
);


--
-- Name: core_tokens; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_tokens (
    id uuid DEFAULT uuidv7() NOT NULL,
    tenant_id uuid DEFAULT (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid NOT NULL,
    token_digest text NOT NULL,
    kind text NOT NULL,
    user_id uuid,
    machine_client_id uuid,
    client_app_id text,
    family_id uuid,
    scopes text[] DEFAULT '{}'::text[] NOT NULL,
    expires_at timestamp(6) with time zone NOT NULL,
    revoked_at timestamp(6) with time zone,
    last_used_at timestamp(6) with time zone,
    created_at timestamp(6) with time zone NOT NULL,
    updated_at timestamp(6) with time zone NOT NULL,
    CONSTRAINT core_tokens_access_lifetime CHECK (((kind <> 'access'::text) OR (expires_at <= (created_at + '24:00:00'::interval)))),
    CONSTRAINT core_tokens_exactly_one_principal CHECK ((num_nonnulls(user_id, machine_client_id) = 1)),
    CONSTRAINT core_tokens_kind_allowed CHECK ((kind = ANY (ARRAY['access'::text, 'refresh'::text]))),
    CONSTRAINT core_tokens_machine_client_details CHECK (((machine_client_id IS NULL) OR ((client_app_id IS NULL) AND (family_id IS NULL)))),
    CONSTRAINT core_tokens_machine_client_forbidden_scopes CHECK (((machine_client_id IS NULL) OR (NOT (scopes && ARRAY['core:tokens:read'::text, 'core:tokens:write'::text, 'core:memberships:read'::text, 'core:memberships:write'::text, 'core:machine_clients:read'::text, 'core:machine_clients:write'::text])))),
    CONSTRAINT core_tokens_refresh_is_user CHECK (((kind <> 'refresh'::text) OR (user_id IS NOT NULL))),
    CONSTRAINT core_tokens_user_details CHECK (((user_id IS NULL) OR ((client_app_id IS NOT NULL) AND (family_id IS NOT NULL))))
);

ALTER TABLE ONLY public.core_tokens FORCE ROW LEVEL SECURITY;


--
-- Name: core_users; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_users (
    id uuid DEFAULT uuidv7() NOT NULL,
    email text NOT NULL,
    email_digest text NOT NULL,
    password_digest text NOT NULL,
    created_at timestamp(6) with time zone NOT NULL,
    updated_at timestamp(6) with time zone NOT NULL
);


--
-- Name: schema_migrations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.schema_migrations (
    version character varying NOT NULL
);


--
-- Name: ar_internal_metadata ar_internal_metadata_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ar_internal_metadata
    ADD CONSTRAINT ar_internal_metadata_pkey PRIMARY KEY (key);


--
-- Name: core_machine_clients core_machine_clients_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_machine_clients
    ADD CONSTRAINT core_machine_clients_pkey PRIMARY KEY (id);


--
-- Name: core_memberships core_memberships_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_memberships
    ADD CONSTRAINT core_memberships_pkey PRIMARY KEY (id);


--
-- Name: core_tenants core_tenants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_tenants
    ADD CONSTRAINT core_tenants_pkey PRIMARY KEY (id);


--
-- Name: core_tokens core_tokens_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_tokens
    ADD CONSTRAINT core_tokens_pkey PRIMARY KEY (id);


--
-- Name: core_users core_users_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_users
    ADD CONSTRAINT core_users_pkey PRIMARY KEY (id);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: index_core_machine_clients_on_client_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_core_machine_clients_on_client_id ON public.core_machine_clients USING btree (client_id);


--
-- Name: index_core_machine_clients_on_tenant_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_core_machine_clients_on_tenant_id ON public.core_machine_clients USING btree (tenant_id);


--
-- Name: index_core_memberships_on_tenant_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_core_memberships_on_tenant_id ON public.core_memberships USING btree (tenant_id);


--
-- Name: index_core_memberships_on_tenant_id_and_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_core_memberships_on_tenant_id_and_user_id ON public.core_memberships USING btree (tenant_id, user_id);


--
-- Name: index_core_tokens_on_tenant_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_core_tokens_on_tenant_id ON public.core_tokens USING btree (tenant_id);


--
-- Name: index_core_tokens_on_tenant_id_and_family_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_core_tokens_on_tenant_id_and_family_id ON public.core_tokens USING btree (tenant_id, family_id);


--
-- Name: index_core_tokens_on_token_digest; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_core_tokens_on_token_digest ON public.core_tokens USING btree (token_digest);


--
-- Name: index_core_users_on_email_digest; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_core_users_on_email_digest ON public.core_users USING btree (email_digest);


--
-- Name: core_machine_clients fk_rails_24159cae3c; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_machine_clients
    ADD CONSTRAINT fk_rails_24159cae3c FOREIGN KEY (owner_membership_id) REFERENCES public.core_memberships(id) ON DELETE SET NULL;


--
-- Name: core_tokens fk_rails_3186ed4b2a; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_tokens
    ADD CONSTRAINT fk_rails_3186ed4b2a FOREIGN KEY (tenant_id) REFERENCES public.core_tenants(id);


--
-- Name: core_memberships fk_rails_53826ef69d; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_memberships
    ADD CONSTRAINT fk_rails_53826ef69d FOREIGN KEY (tenant_id) REFERENCES public.core_tenants(id);


--
-- Name: core_memberships fk_rails_5c778b7c29; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_memberships
    ADD CONSTRAINT fk_rails_5c778b7c29 FOREIGN KEY (user_id) REFERENCES public.core_users(id);


--
-- Name: core_machine_clients fk_rails_7a251c150c; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_machine_clients
    ADD CONSTRAINT fk_rails_7a251c150c FOREIGN KEY (tenant_id) REFERENCES public.core_tenants(id);


--
-- Name: core_tokens fk_rails_8dc0b4ecd1; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_tokens
    ADD CONSTRAINT fk_rails_8dc0b4ecd1 FOREIGN KEY (machine_client_id) REFERENCES public.core_machine_clients(id);


--
-- Name: core_tokens fk_rails_e91440ebed; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_tokens
    ADD CONSTRAINT fk_rails_e91440ebed FOREIGN KEY (user_id) REFERENCES public.core_users(id);


--
-- Name: core_machine_clients auth_lookup; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_lookup ON public.core_machine_clients FOR SELECT TO monova_auth USING (true);


--
-- Name: core_tokens auth_lookup; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY auth_lookup ON public.core_tokens FOR SELECT TO monova_auth USING (true);


--
-- Name: core_machine_clients; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.core_machine_clients ENABLE ROW LEVEL SECURITY;

--
-- Name: core_memberships; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.core_memberships ENABLE ROW LEVEL SECURITY;

--
-- Name: core_tokens; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.core_tokens ENABLE ROW LEVEL SECURITY;

--
-- Name: core_machine_clients tenant_isolation; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY tenant_isolation ON public.core_machine_clients USING ((tenant_id = (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid)) WITH CHECK ((tenant_id = (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid));


--
-- Name: core_memberships tenant_isolation; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY tenant_isolation ON public.core_memberships USING ((tenant_id = (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid)) WITH CHECK ((tenant_id = (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid));


--
-- Name: core_tokens tenant_isolation; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY tenant_isolation ON public.core_tokens USING ((tenant_id = (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid)) WITH CHECK ((tenant_id = (NULLIF(current_setting('app.tenant_id'::text, true), ''::text))::uuid));


--
-- PostgreSQL database dump complete
--

SET search_path TO "$user", public;

INSERT INTO "schema_migrations" (version) VALUES
('20261204111000'),
('20261204110000'),
('20261204101000'),
('20261204100000'),
('20261203120000'),
('20261203110000'),
('20261203100000'),
('20261203090000'),
('20261128100000'),
('20261128090000'),
('20261127090000');

