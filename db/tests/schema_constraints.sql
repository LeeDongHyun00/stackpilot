-- Schema-level guarantees that the application relies on. Run after `flyway migrate`:
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f db/tests/schema_constraints.sql
-- Everything runs in one transaction that is rolled back, so the database is left untouched.
BEGIN;

-- Runs a statement and fails the script unless it raises the expected SQLSTATE.
CREATE FUNCTION pg_temp.expect_error(statement text, expected_state text, description text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE statement;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = expected_state THEN
      RAISE NOTICE 'ok: %', description;
      RETURN;
    END IF;
    RAISE EXCEPTION 'FAILED: % (expected SQLSTATE %, got % - %)', description, expected_state, SQLSTATE, SQLERRM;
  END;
  RAISE EXCEPTION 'FAILED: % (statement succeeded but should have been rejected)', description;
END;
$$;

INSERT INTO users (id, github_user_id, github_login)
VALUES ('00000000-0000-0000-0000-000000000001', 1, 'octocat');

INSERT INTO services (id, owner_id, name)
VALUES ('00000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-000000000001', 'my-app');

INSERT INTO config_items (id, service_id, key, label, sensitivity, origin)
VALUES ('00000000-0000-0000-0000-000000000020', '00000000-0000-0000-0000-000000000010',
        'supabase.secret_key', 'Supabase secret key', 'secret', 'supabase');

-- Raw secret values must never land in the inventory: only HMAC fingerprints are accepted.
SELECT pg_temp.expect_error($sql$
  INSERT INTO config_usages (config_item_id, location_kind, location_ref, update_method,
                             value_fingerprint, fingerprint_source)
  VALUES ('00000000-0000-0000-0000-000000000020', 'vercel_env', 'SUPABASE_SECRET_KEY@production', 'api',
          'sb_secret_this_is_a_raw_value', 'written')
$sql$, '23514', 'config_usages rejects a raw value in value_fingerprint');

-- A fingerprint must say whether it was read back or recorded at write time.
SELECT pg_temp.expect_error($sql$
  INSERT INTO config_usages (config_item_id, location_kind, location_ref, update_method, value_fingerprint)
  VALUES ('00000000-0000-0000-0000-000000000020', 'vercel_env', 'SUPABASE_SECRET_KEY@production', 'api',
          'hmac-sha256:v1:' || repeat('a', 64))
$sql$, '23514', 'config_usages rejects a fingerprint without its source');

-- Vercel Secret env vars are write-only, so the fingerprint is the one recorded when written.
INSERT INTO config_usages (config_item_id, location_kind, location_ref, update_method,
                           value_fingerprint, fingerprint_source)
VALUES ('00000000-0000-0000-0000-000000000020', 'vercel_env', 'SUPABASE_SECRET_KEY@production', 'api',
        'hmac-sha256:v1:' || repeat('a', 64), 'written');

-- Unreadable locations (GitHub Actions secrets) are tracked without a fingerprint.
INSERT INTO config_usages (config_item_id, location_kind, location_ref, update_method)
VALUES ('00000000-0000-0000-0000-000000000020', 'github_actions_secret', 'SUPABASE_SECRET_KEY', 'api');

-- Token-based connections must carry the full credential envelope.
SELECT pg_temp.expect_error($sql$
  INSERT INTO provider_connections (user_id, provider, external_account_id, auth_type)
  VALUES ('00000000-0000-0000-0000-000000000001', 'vercel', 'team_1', 'oauth')
$sql$, '23514', 'active OAuth connection without credentials is rejected');

SELECT pg_temp.expect_error($sql$
  INSERT INTO provider_connections (user_id, provider, external_account_id, auth_type,
                                    credential_ciphertext, credential_kek_id)
  VALUES ('00000000-0000-0000-0000-000000000001', 'vercel', 'team_1', 'oauth', '\x01', 'kek-1')
$sql$, '23514', 'partial credential envelope is rejected');

INSERT INTO provider_connections (user_id, provider, external_account_id, auth_type,
                                  credential_ciphertext, credential_dek_ciphertext, credential_kek_id)
VALUES ('00000000-0000-0000-0000-000000000001', 'vercel', 'team_1', 'oauth', '\x01', '\x02', 'kek-1');

-- App installations (GitHub App, Vercel Integration) store no token, and revoked
-- connections may be crypto-shredded.
INSERT INTO provider_connections (user_id, provider, external_account_id, auth_type)
VALUES ('00000000-0000-0000-0000-000000000001', 'github', '12345', 'app_installation'),
       ('00000000-0000-0000-0000-000000000001', 'vercel', 'team_2', 'app_installation');

INSERT INTO provider_connections (user_id, provider, external_account_id, auth_type, status)
VALUES ('00000000-0000-0000-0000-000000000001', 'cloudflare', 'acct_1', 'api_token', 'revoked');

-- A plan cannot leave draft without an explicit approval timestamp.
SELECT pg_temp.expect_error($sql$
  INSERT INTO change_plans (service_id, created_by, kind, status)
  VALUES ('00000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-000000000001',
          'connect_domain', 'applying')
$sql$, '23514', 'applying a plan without approval is rejected');

INSERT INTO change_plans (service_id, created_by, kind, status, approved_at)
VALUES ('00000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-000000000001',
        'connect_domain', 'applying', now());

-- Audit entries are append-only.
INSERT INTO audit_logs (actor_user_id, action) VALUES ('00000000-0000-0000-0000-000000000001', 'plan.approved');

SELECT pg_temp.expect_error($sql$
  UPDATE audit_logs SET action = 'tampered'
$sql$, 'P0001', 'audit_logs rows cannot be updated');

-- updated_at is maintained by the database, not by each backend implementation.
UPDATE services SET name = 'renamed', updated_at = '2000-01-01'
WHERE id = '00000000-0000-0000-0000-000000000010';

DO $$
BEGIN
  IF (SELECT updated_at FROM services WHERE id = '00000000-0000-0000-0000-000000000010') < now() THEN
    RAISE EXCEPTION 'FAILED: set_updated_at trigger did not refresh services.updated_at';
  END IF;
  RAISE NOTICE 'ok: updated_at is refreshed by trigger';
END;
$$;

ROLLBACK;
