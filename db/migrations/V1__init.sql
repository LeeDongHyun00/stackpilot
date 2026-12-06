-- V1: core domain model for stackpilot.
-- Flyway owns the schema (see docs/adr/0002). Application code never creates or alters tables,
-- so any backend implementation (NestJS now, Spring later) can run against the same database.

-- Keeps updated_at honest even when rows are modified outside the application.
CREATE FUNCTION set_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- Users: sign-in is GitHub only, so the GitHub user id is the stable identity.
-- ---------------------------------------------------------------------------
CREATE TABLE users (
  id             uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  github_user_id bigint      NOT NULL UNIQUE,
  github_login   text        NOT NULL,
  display_name   text,
  email          text,
  avatar_url     text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);

CREATE TRIGGER users_set_updated_at BEFORE UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ---------------------------------------------------------------------------
-- Provider connections: one row per external account a user has connected.
-- Credentials are envelope-encrypted (docs/adr/0003): the payload is encrypted with a
-- per-row data key, and only the KMS-wrapped data key is stored next to it.
-- ---------------------------------------------------------------------------
CREATE TABLE provider_connections (
  id                        uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id                   uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  provider                  text        NOT NULL
    CHECK (provider IN ('github', 'vercel', 'supabase', 'cloudflare')),
  -- GitHub installation id, Vercel team/user id, Supabase organization id, or Cloudflare account id.
  external_account_id       text        NOT NULL,
  external_account_name     text,
  -- app_installation: GitHub App or Vercel Integration installs. Short-lived tokens are minted on
  -- demand with stackpilot's own app credentials, so nothing user-specific is stored.
  auth_type                 text        NOT NULL
    CHECK (auth_type IN ('app_installation', 'oauth', 'api_token')),
  granted_scopes            text[]      NOT NULL DEFAULT '{}',
  credential_ciphertext     bytea,
  credential_dek_ciphertext bytea,
  credential_kek_id         text,
  credential_expires_at     timestamptz,
  status                    text        NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'revoked', 'error')),
  status_detail             text,
  last_verified_at          timestamptz,
  created_at                timestamptz NOT NULL DEFAULT now(),
  updated_at                timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, provider, external_account_id),
  -- The three envelope parts are only meaningful together.
  CONSTRAINT provider_connections_credential_complete CHECK (
    (credential_ciphertext IS NULL) = (credential_dek_ciphertext IS NULL)
    AND (credential_ciphertext IS NULL) = (credential_kek_id IS NULL)
  ),
  -- Every non-installation connection must hold a credential while usable;
  -- revoked ones are crypto-shredded by deleting the envelope.
  CONSTRAINT provider_connections_credential_required CHECK (
    auth_type = 'app_installation'
    OR status = 'revoked'
    OR credential_ciphertext IS NOT NULL
  )
);

CREATE TRIGGER provider_connections_set_updated_at BEFORE UPDATE ON provider_connections
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ---------------------------------------------------------------------------
-- Services: what a beginner thinks of as "my app", grouping its resources across providers.
-- ---------------------------------------------------------------------------
CREATE TABLE services (
  id         uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id   uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  name       text        NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 100),
  framework  text        NOT NULL DEFAULT 'nextjs' CHECK (framework IN ('nextjs')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (owner_id, name)
);

CREATE TRIGGER services_set_updated_at BEFORE UPDATE ON services
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE service_resources (
  id            uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  service_id    uuid        NOT NULL REFERENCES services (id) ON DELETE CASCADE,
  -- RESTRICT: disconnecting an account must first detach the resources that depend on it.
  connection_id uuid        NOT NULL REFERENCES provider_connections (id) ON DELETE RESTRICT,
  kind          text        NOT NULL
    CHECK (kind IN ('github_repository', 'vercel_project', 'supabase_project', 'cloudflare_zone')),
  external_id   text        NOT NULL,
  display_name  text,
  -- Last observed provider state (e.g. production URL, linked repo). Never holds secret values.
  metadata      jsonb       NOT NULL DEFAULT '{}',
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  -- MVP: a service has at most one resource of each kind.
  UNIQUE (service_id, kind),
  -- A provider resource belongs to a single service, so change plans never collide.
  UNIQUE (connection_id, kind, external_id)
);

CREATE TRIGGER service_resources_set_updated_at BEFORE UPDATE ON service_resources
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ---------------------------------------------------------------------------
-- Config inventory: logical settings (keys, URLs, domains) and every place they are stored or used.
-- Raw values are never persisted; usages keep only an HMAC fingerprint to detect drift.
-- ---------------------------------------------------------------------------
CREATE TABLE config_items (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  service_id  uuid        NOT NULL REFERENCES services (id) ON DELETE CASCADE,
  -- Logical key such as 'supabase.secret_key' or 'site.url'; not tied to any env var name.
  key         text        NOT NULL CHECK (key ~ '^[a-z0-9_]+(\.[a-z0-9_]+)*$'),
  label       text        NOT NULL,
  sensitivity text        NOT NULL CHECK (sensitivity IN ('public', 'secret')),
  -- Where the authoritative value comes from, e.g. 'supabase' for project keys or 'user' for typed input.
  origin      text        NOT NULL CHECK (origin IN ('github', 'vercel', 'supabase', 'cloudflare', 'external', 'user')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (service_id, key)
);

CREATE TRIGGER config_items_set_updated_at BEFORE UPDATE ON config_items
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE config_usages (
  id                 uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  config_item_id     uuid        NOT NULL REFERENCES config_items (id) ON DELETE CASCADE,
  location_kind      text        NOT NULL CHECK (location_kind IN (
                                   'vercel_env',
                                   'github_actions_secret',
                                   'supabase_auth_setting',
                                   'supabase_function_secret',
                                   'code_reference',
                                   'external_console',
                                   'local_env_file'
                                 )),
  -- e.g. 'NEXT_PUBLIC_SUPABASE_URL@production', 'auth.site_url', 'src/lib/supabase.ts:3'.
  location_ref       text        NOT NULL,
  -- How this location is updated when the value changes; drives the change-impact checklist.
  update_method      text        NOT NULL CHECK (update_method IN ('api', 'pull_request', 'manual')),
  -- The format check also rejects raw values written here by mistake.
  value_fingerprint  text        CHECK (value_fingerprint ~ '^hmac-sha256:v[0-9]+:[0-9a-f]{64}$'),
  -- 'observed': read back from the provider, so out-of-band edits are detected.
  -- 'written': recorded when stackpilot wrote a write-only value (Vercel Secret env vars,
  -- GitHub Actions secrets); edits made elsewhere cannot be detected for these.
  -- Both NULL when the value has never been seen.
  fingerprint_source text        CHECK (fingerprint_source IN ('observed', 'written')),
  observed_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (config_item_id, location_kind, location_ref),
  CONSTRAINT config_usages_fingerprint_source_pair CHECK (
    (value_fingerprint IS NULL) = (fingerprint_source IS NULL)
  )
);

-- ---------------------------------------------------------------------------
-- Change plans: every write to a provider is planned, confirmed, applied step by step and verified.
-- ---------------------------------------------------------------------------
CREATE TABLE change_plans (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  service_id  uuid        NOT NULL REFERENCES services (id) ON DELETE CASCADE,
  created_by  uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  -- Plan type such as 'connect_domain' or 'rotate_secret'; validated by the application.
  kind        text        NOT NULL,
  status      text        NOT NULL DEFAULT 'draft'
    CHECK (status IN ('draft', 'approved', 'applying', 'succeeded', 'failed', 'cancelled')),
  -- Non-secret inputs only. Secret inputs are handled out of band (docs/adr/0003).
  input       jsonb       NOT NULL DEFAULT '{}',
  approved_at timestamptz,
  finished_at timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  -- Nothing may run without an explicit user confirmation.
  CONSTRAINT change_plans_approved_before_apply CHECK (
    status IN ('draft', 'cancelled') OR approved_at IS NOT NULL
  )
);

CREATE INDEX change_plans_service_created_idx ON change_plans (service_id, created_at DESC);

CREATE TRIGGER change_plans_set_updated_at BEFORE UPDATE ON change_plans
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE change_steps (
  id              uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  plan_id         uuid        NOT NULL REFERENCES change_plans (id) ON DELETE CASCADE,
  position        integer     NOT NULL CHECK (position >= 0),
  provider        text        NOT NULL CHECK (provider IN ('github', 'vercel', 'supabase', 'cloudflare', 'external')),
  -- Adapter action such as 'vercel.env.upsert' or 'cloudflare.dns.create'.
  action          text        NOT NULL,
  update_method   text        NOT NULL CHECK (update_method IN ('api', 'pull_request', 'manual')),
  params          jsonb       NOT NULL DEFAULT '{}',
  before_state    jsonb,
  after_state     jsonb,
  status          text        NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'running', 'succeeded', 'failed', 'skipped', 'compensated')),
  attempts        integer     NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  -- Retries reuse the key so a provider call that succeeded but timed out is not applied twice.
  idempotency_key text        NOT NULL UNIQUE,
  last_error      jsonb,
  started_at      timestamptz,
  finished_at     timestamptz,
  UNIQUE (plan_id, position)
);

-- ---------------------------------------------------------------------------
-- Audit log: who changed what, kept even after the actor or service is deleted.
-- No foreign keys on purpose, so history survives deletions without being rewritten.
-- ---------------------------------------------------------------------------
CREATE TABLE audit_logs (
  id            bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_user_id uuid,
  service_id    uuid,
  action        text        NOT NULL,
  target        text,
  -- Must never contain raw secret values; reference fingerprints instead.
  detail        jsonb       NOT NULL DEFAULT '{}',
  occurred_at   timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX audit_logs_service_occurred_idx ON audit_logs (service_id, occurred_at DESC);
CREATE INDEX audit_logs_actor_occurred_idx ON audit_logs (actor_user_id, occurred_at DESC);

-- Entries are immutable. DELETE stays allowed so a retention job can expire old entries.
CREATE FUNCTION reject_audit_log_update() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'audit_logs entries are immutable';
END;
$$;

CREATE TRIGGER audit_logs_immutable BEFORE UPDATE ON audit_logs
  FOR EACH ROW EXECUTE FUNCTION reject_audit_log_update();
