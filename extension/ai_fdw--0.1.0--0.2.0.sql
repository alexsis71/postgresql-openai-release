-- ai_fdw 0.2.0 built from commit 7911d97b61b764b4c61109646e68ac31b39976e6
-- ai_fdw: unified transport for OpenAI-compatible model APIs.
-- Transport Core only: connection, authorization, HTTP, centralized errors.
-- No application prompts, Skills, or semantic validation live here.
--
-- HTTP egress goes through a single controlled libcurl path (ai_fdw.so,
-- ai_fdw._http_request) with redirects disabled. pgsql-http remains installed
-- as a compatibility dependency but is NOT used for egress: pgsql-http 1.7.2
-- force-enables redirect following with no runtime control. ai_fdw.so is
-- therefore REQUIRED for transport; without it CREATE EXTENSION fails.

-- The ai_fdw schema itself is created by CREATE EXTENSION from the control
-- file; do not CREATE SCHEMA here (it would conflict with extension membership).
REVOKE ALL ON SCHEMA ai_fdw FROM PUBLIC;
GRANT USAGE ON SCHEMA ai_fdw TO PUBLIC;

-- Close direct public access to pgsql-http so the transport cannot be bypassed.
DO $http_lockdown$
DECLARE
    v_schema text;
BEGIN
    SELECT n.nspname INTO v_schema
    FROM pg_catalog.pg_extension e
    JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
    WHERE e.extname = 'http';
    IF v_schema IS NULL THEN
        RAISE EXCEPTION 'pgsql-http must be installed before ai_fdw';
    END IF;
    EXECUTE format('REVOKE ALL ON SCHEMA %I FROM PUBLIC', v_schema);
    EXECUTE format('REVOKE ALL ON ALL FUNCTIONS IN SCHEMA %I FROM PUBLIC', v_schema);
END;
$http_lockdown$;

-- Remove the 0.1.0 pgsql-http egress wrappers on upgrade (egress is now the
-- controlled libcurl path below). Idempotent on fresh installs.
DROP FUNCTION IF EXISTS ai_fdw._http_init();
DROP FUNCTION IF EXISTS ai_fdw._http_get(text);
DROP FUNCTION IF EXISTS ai_fdw._http_post(text, text);
DROP FUNCTION IF EXISTS ai_fdw._http_post_auth(text, text, text);
DROP FUNCTION IF EXISTS ai_fdw._http_get_auth(text, text);

-- Controlled libcurl egress. Returns the ORIGINAL response status (a 3xx is
-- returned, never followed). Connection/timeout failures raise SQLSTATE 08006.
-- Requires ai_fdw.so; CREATE EXTENSION / UPDATE fails clearly when it is absent.
CREATE OR REPLACE FUNCTION ai_fdw._http_request(
    p_method text, p_url text, p_key text, p_body text, p_content_type text,
    p_connect_timeout_ms integer, p_timeout_ms integer, p_max_response_bytes bigint,
    OUT status integer, OUT content text)
RETURNS record
LANGUAGE c AS '$libdir/ai_fdw', 'ai_fdw_http';
REVOKE ALL ON FUNCTION ai_fdw._http_request(text, text, text, text, text, integer, integer, bigint) FROM PUBLIC;

-- Protected secret store. Only references (secret_ref) travel through
-- USER MAPPING options; key material never appears in catalogs or logs.
-- A secret may be bound to one foreign server and its endpoint; an empty
-- allowed_roles denies use until roles are granted explicitly.
CREATE TABLE IF NOT EXISTS ai_fdw.secret (
    name text PRIMARY KEY CHECK (name ~ '^[a-z0-9_]{1,64}$'),
    api_key text NOT NULL CHECK (length(api_key) BETWEEN 8 AND 4096),
    allowed_roles oid[] NOT NULL DEFAULT '{}',
    server_name name,
    endpoint text,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE ai_fdw.secret ADD COLUMN IF NOT EXISTS server_name name;
ALTER TABLE ai_fdw.secret ADD COLUMN IF NOT EXISTS endpoint text;
REVOKE ALL ON ai_fdw.secret FROM PUBLIC;

CREATE OR REPLACE FUNCTION ai_fdw.set_secret(p_name text, p_api_key text,
    p_roles regrole[] DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog
AS $function$
BEGIN
    IF p_name IS NULL OR p_name !~ '^[a-z0-9_]{1,64}$' THEN
        RAISE EXCEPTION 'Secret name must match ^[a-z0-9_]{1,64}$' USING ERRCODE = '22023';
    END IF;
    IF p_api_key IS NULL OR length(p_api_key) NOT BETWEEN 8 AND 4096 THEN
        RAISE EXCEPTION 'Invalid bearer token length' USING ERRCODE = '22023';
    END IF;
    IF array_position(p_roles, NULL::regrole) IS NOT NULL THEN
        RAISE EXCEPTION 'Secret roles cannot contain NULL' USING ERRCODE = '22023';
    END IF;
    INSERT INTO ai_fdw.secret (name, api_key, allowed_roles)
    VALUES (p_name, p_api_key, coalesce(p_roles::oid[], '{}'))
    ON CONFLICT (name) DO UPDATE SET api_key = EXCLUDED.api_key,
        allowed_roles = coalesce(p_roles::oid[], secret.allowed_roles);
END;
$function$;
REVOKE ALL ON FUNCTION ai_fdw.set_secret(text, text, regrole[]) FROM PUBLIC;

-- Bind a secret to a specific foreign server and its current base_url. Once
-- bound, the secret is refused on any other server or after the endpoint
-- changes. Creating a USER MAPPING alone never grants access to the secret.
CREATE OR REPLACE FUNCTION ai_fdw.bind_secret(p_name text, p_server name)
RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog
AS $function$
DECLARE
    v_base text;
BEGIN
    SELECT coalesce(jsonb_object_agg(option_name, option_value), '{}'::jsonb)->>'base_url'
    INTO v_base FROM pg_catalog.pg_options_to_table(
        (SELECT srvoptions FROM pg_catalog.pg_foreign_server WHERE srvname = p_server));
    IF v_base IS NULL THEN
        RAISE EXCEPTION 'Unknown ai_fdw server: %', p_server USING ERRCODE = '42704';
    END IF;
    UPDATE ai_fdw.secret SET server_name = p_server, endpoint = v_base WHERE name = p_name;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Secret % is not configured', p_name USING ERRCODE = '42704';
    END IF;
END;
$function$;
REVOKE ALL ON FUNCTION ai_fdw.bind_secret(text, name) FROM PUBLIC;

-- Option validator for the FDW, servers, user mappings and foreign tables.
CREATE OR REPLACE FUNCTION ai_fdw.fdw_validator(p_options text[], p_catalog oid)
RETURNS void
LANGUAGE plpgsql
AS $function$
DECLARE
    v_opts jsonb;
    v_base text;
    v_val text;
BEGIN
    SELECT coalesce(jsonb_object_agg(option_name, option_value), '{}'::jsonb)
    INTO v_opts FROM pg_catalog.pg_options_to_table(p_options);

    IF p_catalog = 'pg_foreign_data_wrapper'::regclass THEN
        IF v_opts <> '{}'::jsonb THEN
            RAISE EXCEPTION 'ai_fdw wrapper accepts no options' USING ERRCODE = '22023';
        END IF;
        RETURN;
    END IF;

    IF p_catalog = 'pg_foreign_server'::regclass THEN
        v_base := v_opts->>'base_url';
        IF v_base IS NULL OR v_base !~ '^https?://[^/?#@[:space:]]+(/[^?#[:space:]]*)?/v1$' THEN
            RAISE EXCEPTION 'base_url must be an HTTP(S) URL ending in /v1' USING ERRCODE = '22023';
        END IF;
        FOREACH v_val IN ARRAY ARRAY['timeout_ms', 'connect_timeout_ms', 'max_request_bytes'] LOOP
            IF v_opts ? v_val AND (v_opts->>v_val) !~ '^[0-9]+$' THEN
                RAISE EXCEPTION '% must be a positive integer', v_val USING ERRCODE = '22023';
            END IF;
        END LOOP;
        IF v_opts ? 'timeout_ms' AND (v_opts->>'timeout_ms')::integer NOT BETWEEN 1000 AND 180000 THEN
            RAISE EXCEPTION 'timeout_ms must be between 1000 and 180000' USING ERRCODE = '22023';
        END IF;
        IF v_opts ? 'connect_timeout_ms' AND (v_opts->>'connect_timeout_ms')::integer NOT BETWEEN 100 AND 30000 THEN
            RAISE EXCEPTION 'connect_timeout_ms must be between 100 and 30000' USING ERRCODE = '22023';
        END IF;
        IF v_opts ? 'max_request_bytes' AND (v_opts->>'max_request_bytes')::integer NOT BETWEEN 1024 AND 16777216 THEN
            RAISE EXCEPTION 'max_request_bytes must be between 1024 and 16777216' USING ERRCODE = '22023';
        END IF;
        IF v_opts ? 'allow_public_mapping' AND v_opts->>'allow_public_mapping' NOT IN ('true', 'false') THEN
            RAISE EXCEPTION 'allow_public_mapping must be true or false' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM jsonb_object_keys(v_opts) k
                   WHERE k NOT IN ('base_url', 'timeout_ms', 'connect_timeout_ms',
                                   'max_request_bytes', 'allow_public_mapping')) THEN
            RAISE EXCEPTION 'Unknown ai_fdw server option' USING ERRCODE = '22023';
        END IF;
        RETURN;
    END IF;

    IF p_catalog = 'pg_user_mapping'::regclass THEN
        IF v_opts ? 'secret_ref' AND v_opts->>'secret_ref' !~ '^[a-z0-9_]{1,64}$' THEN
            RAISE EXCEPTION 'secret_ref must match ^[a-z0-9_]{1,64}$' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM jsonb_object_keys(v_opts) k WHERE k <> 'secret_ref') THEN
            RAISE EXCEPTION 'Unknown ai_fdw user mapping option' USING ERRCODE = '22023';
        END IF;
        RETURN;
    END IF;

    IF p_catalog = 'pg_foreign_table'::regclass THEN
        IF v_opts->>'resource' IS NULL OR v_opts->>'resource' NOT IN ('models', 'structured_query') THEN
            RAISE EXCEPTION 'resource must be models or structured_query' USING ERRCODE = '22023';
        END IF;
        IF v_opts->>'resource' = 'structured_query' THEN
            IF nullif(btrim(v_opts->>'source'), '') IS NULL THEN
                RAISE EXCEPTION 'structured_query requires a source option' USING ERRCODE = '22023';
            END IF;
            IF nullif(btrim(v_opts->>'profile'), '') IS NULL THEN
                RAISE EXCEPTION 'structured_query requires a profile option' USING ERRCODE = '22023';
            END IF;
        END IF;
        -- 'engine' is NOT a public option: the extraction engine is a fixed
        -- trusted function in the handler, never user-supplied SQL.
        IF EXISTS (SELECT 1 FROM jsonb_object_keys(v_opts) k
                   WHERE k NOT IN ('resource', 'source', 'profile', 'skill', 'instruction')) THEN
            RAISE EXCEPTION 'Unknown ai_fdw table option' USING ERRCODE = '22023';
        END IF;
        RETURN;
    END IF;

    RAISE EXCEPTION 'ai_fdw validator called for unexpected catalog %', p_catalog;
END;
$function$;

-- Idempotent: on upgrade the wrapper already exists; keep it and its options.
DO $wrapper$
BEGIN
    CREATE FOREIGN DATA WRAPPER ai_fdw NO HANDLER VALIDATOR ai_fdw.fdw_validator;
EXCEPTION WHEN duplicate_object THEN
    NULL;
END;
$wrapper$;

-- Effective-role resolution shared with postgresql_openai conventions:
-- SET ROLE is honored through the role GUC; SECURITY DEFINER bodies still
-- see the original session role, never the definer.
CREATE OR REPLACE FUNCTION ai_fdw._effective_role()
RETURNS name
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT coalesce(nullif(current_setting('role', true), 'none'), session_user::text)::name;
$function$;
REVOKE ALL ON FUNCTION ai_fdw._effective_role() FROM PUBLIC;

-- Resolves server + user mapping + secret for the effective role.
-- Personal mapping failures never fall back to PUBLIC credentials.
-- A secret with an empty allowlist is refused; a bound secret is refused on
-- any other server or after its endpoint changes. All refusals happen before
-- any HTTP request is made.
CREATE OR REPLACE FUNCTION ai_fdw._resolve(p_server name)
RETURNS TABLE(base_url text, api_key text, timeout_ms integer,
              connect_timeout_ms integer, max_request_bytes integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $function$
DECLARE
    v_caller name := ai_fdw._effective_role();
    v_caller_oid oid;
    v_server_oid oid;
    v_opts jsonb;
    v_um_opts jsonb;
    v_secret_ref text;
    v_secret ai_fdw.secret%ROWTYPE;
BEGIN
    SELECT s.oid INTO v_server_oid
    FROM pg_catalog.pg_foreign_server s
    JOIN pg_catalog.pg_foreign_data_wrapper w ON w.oid = s.srvfdw
    WHERE s.srvname = p_server AND w.fdwname = 'ai_fdw';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Unknown ai_fdw server: %', p_server USING ERRCODE = '42704';
    END IF;
    IF NOT pg_catalog.has_server_privilege(v_caller, v_server_oid, 'USAGE') THEN
        RAISE EXCEPTION 'Permission denied for server %', p_server USING ERRCODE = '42501';
    END IF;

    SELECT coalesce(jsonb_object_agg(option_name, option_value), '{}'::jsonb)
    INTO v_opts FROM pg_catalog.pg_options_to_table(
        (SELECT srvoptions FROM pg_catalog.pg_foreign_server WHERE oid = v_server_oid));

    SELECT oid INTO v_caller_oid FROM pg_catalog.pg_roles WHERE rolname = v_caller;
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_user_mapping
               WHERE umserver = v_server_oid AND umuser = v_caller_oid) THEN
        SELECT coalesce(jsonb_object_agg(option_name, option_value), '{}'::jsonb)
        INTO v_um_opts FROM pg_catalog.pg_options_to_table(
            (SELECT umoptions FROM pg_catalog.pg_user_mapping
             WHERE umserver = v_server_oid AND umuser = v_caller_oid));
    ELSE
        IF coalesce(v_opts->>'allow_public_mapping', 'false') = 'true'
           AND EXISTS (SELECT 1 FROM pg_catalog.pg_user_mapping
                       WHERE umserver = v_server_oid AND umuser = 0) THEN
            SELECT coalesce(jsonb_object_agg(option_name, option_value), '{}'::jsonb)
            INTO v_um_opts FROM pg_catalog.pg_options_to_table(
                (SELECT umoptions FROM pg_catalog.pg_user_mapping
                 WHERE umserver = v_server_oid AND umuser = 0));
        ELSE
            RAISE EXCEPTION 'No user mapping for role % on server %', v_caller, p_server
                USING ERRCODE = '42501';
        END IF;
    END IF;

    v_secret_ref := v_um_opts->>'secret_ref';
    IF v_secret_ref IS NOT NULL THEN
        SELECT * INTO v_secret FROM ai_fdw.secret WHERE name = v_secret_ref;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Secret % is not configured', v_secret_ref USING ERRCODE = '42704';
        END IF;
        IF cardinality(v_secret.allowed_roles) = 0 THEN
            RAISE EXCEPTION 'Secret % has no allowed roles; grant access explicitly', v_secret_ref
                USING ERRCODE = '42501';
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM pg_catalog.pg_roles r
            WHERE r.oid = ANY(v_secret.allowed_roles)
              AND pg_catalog.pg_has_role(v_caller, r.oid, 'USAGE')) THEN
            RAISE EXCEPTION 'Role % is not allowed to use secret %', v_caller, v_secret_ref
                USING ERRCODE = '42501';
        END IF;
        IF v_secret.server_name IS NOT NULL THEN
            IF v_secret.server_name <> p_server THEN
                RAISE EXCEPTION 'Secret % is bound to server %, not %',
                    v_secret_ref, v_secret.server_name, p_server USING ERRCODE = '42501';
            END IF;
            IF v_secret.endpoint IS NOT NULL AND v_secret.endpoint <> (v_opts->>'base_url') THEN
                RAISE EXCEPTION 'Secret % endpoint no longer matches server %', v_secret_ref, p_server
                    USING ERRCODE = '42501';
            END IF;
        END IF;
    END IF;

    RETURN QUERY SELECT
        v_opts->>'base_url',
        v_secret.api_key,
        coalesce((v_opts->>'timeout_ms')::integer, 90000),
        coalesce((v_opts->>'connect_timeout_ms')::integer, 3000),
        coalesce((v_opts->>'max_request_bytes')::integer, 1048576);
END;
$function$;
REVOKE ALL ON FUNCTION ai_fdw._resolve(name) FROM PUBLIC;

-- Centralized HTTP error classification. Messages never contain credentials.
-- A 3xx is a refused redirect (the controlled transport never follows it).
CREATE OR REPLACE FUNCTION ai_fdw._raise_http_error(p_status integer, p_content text, p_server name)
RETURNS void
LANGUAGE plpgsql
AS $function$
DECLARE
    v_code text;
BEGIN
    IF p_status BETWEEN 300 AND 399 THEN
        RAISE EXCEPTION 'Model API redirect refused for server % (HTTP %)', p_server, p_status
            USING ERRCODE = '58000';
    END IF;
    BEGIN
        v_code := nullif(btrim(p_content::jsonb #>> '{error,code}'), '');
        IF v_code IS NULL THEN
            v_code := nullif(btrim(p_content::jsonb #>> '{error,type}'), '');
        END IF;
    EXCEPTION WHEN OTHERS THEN
        v_code := NULL;
    END;
    -- IR10: never echo arbitrary provider text. Keep only a short, safe code
    -- token so 4xx diagnostics cannot leak sensitive response content.
    v_code := nullif(left(regexp_replace(coalesce(v_code, ''), '[^A-Za-z0-9_.-]', '', 'g'), 64), '');
    IF p_status IN (401, 403) THEN
        RAISE EXCEPTION 'Model API authorization failed for server % (HTTP %)', p_server, p_status
            USING ERRCODE = '28000';
    ELSIF p_status = 429 THEN
        RAISE EXCEPTION 'Model API rate limit exceeded for server % (HTTP 429)', p_server
            USING ERRCODE = '53300';
    ELSIF p_status BETWEEN 500 AND 599 THEN
        RAISE EXCEPTION 'Model API server error for server % (HTTP %)', p_server, p_status
            USING ERRCODE = '08006';
    ELSE
        RAISE EXCEPTION 'Model API request failed for server % (HTTP %, code %)',
            p_server, p_status, coalesce(v_code, 'unknown') USING ERRCODE = '08006';
    END IF;
END;
$function$;
REVOKE ALL ON FUNCTION ai_fdw._raise_http_error(integer, text, name) FROM PUBLIC;

-- Shared egress: resolve binding, enforce request size, call the controlled
-- libcurl path, classify the response. Response body is capped at 16 MiB.
CREATE OR REPLACE FUNCTION ai_fdw._post(p_server name, p_path text, p_request jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET log_min_messages = warning
SET client_min_messages = warning
AS $function$
DECLARE
    v_binding record;
    v_status integer;
    v_content text;
    v_payload jsonb;
BEGIN
    IF jsonb_typeof(p_request) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Transport request must be a JSON object' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO v_binding FROM ai_fdw._resolve(p_server);
    IF octet_length(p_request::text) > v_binding.max_request_bytes THEN
        RAISE EXCEPTION 'Request exceeds max_request_bytes (%) of server %',
            v_binding.max_request_bytes, p_server USING ERRCODE = '54000';
    END IF;

    SELECT status, content INTO v_status, v_content
    FROM ai_fdw._http_request('POST', v_binding.base_url || p_path, v_binding.api_key,
        p_request::text, 'application/json', v_binding.connect_timeout_ms,
        v_binding.timeout_ms, 16777216);

    IF v_status NOT BETWEEN 200 AND 299 THEN
        PERFORM ai_fdw._raise_http_error(v_status, v_content, p_server);
    END IF;
    BEGIN
        v_payload := v_content::jsonb;
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'Model API returned a non-JSON response for server %', p_server
            USING ERRCODE = '22P02';
    END;
    IF v_binding.api_key IS NOT NULL AND strpos(v_content, v_binding.api_key) > 0 THEN
        RAISE EXCEPTION 'Model API response contained credential material' USING ERRCODE = '22023';
    END IF;
    RETURN v_payload;
END;
$function$;
REVOKE ALL ON FUNCTION ai_fdw._post(name, text, jsonb) FROM PUBLIC;

CREATE OR REPLACE FUNCTION ai_fdw.complete(p_server name, p_request jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET log_min_messages = warning
SET client_min_messages = warning
AS $function$
DECLARE
    v_binding record;
    v_payload jsonb;
    v_status integer;
    v_content text;
BEGIN
    SELECT * INTO v_binding FROM ai_fdw._resolve(p_server);
    IF jsonb_typeof(p_request) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Transport request must be a JSON object' USING ERRCODE = '22023';
    END IF;
    IF octet_length(p_request::text) > v_binding.max_request_bytes THEN
        RAISE EXCEPTION 'Request exceeds max_request_bytes (%) of server %',
            v_binding.max_request_bytes, p_server USING ERRCODE = '54000';
    END IF;
    SELECT status, content INTO v_status, v_content
    FROM ai_fdw._http_request('POST', v_binding.base_url || '/chat/completions',
        v_binding.api_key, p_request::text, 'application/json',
        v_binding.connect_timeout_ms, v_binding.timeout_ms, 16777216);
    IF v_status NOT BETWEEN 200 AND 299 THEN
        PERFORM ai_fdw._raise_http_error(v_status, v_content, p_server);
    END IF;
    BEGIN
        v_payload := v_content::jsonb;
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'Model API returned a non-JSON response for server %', p_server
            USING ERRCODE = '22P02';
    END;
    IF v_binding.api_key IS NOT NULL AND strpos(v_content, v_binding.api_key) > 0 THEN
        RAISE EXCEPTION 'Model API response contained credential material' USING ERRCODE = '22023';
    END IF;
    IF jsonb_typeof(v_payload->'choices') IS DISTINCT FROM 'array'
       OR jsonb_array_length(v_payload->'choices') = 0 THEN
        RAISE EXCEPTION 'Completion response is missing a non-empty choices array' USING ERRCODE = '22P02';
    END IF;
    RETURN v_payload;
END;
$function$;

CREATE OR REPLACE FUNCTION ai_fdw.models(p_server name)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET log_min_messages = warning
SET client_min_messages = warning
AS $function$
DECLARE
    v_binding record;
    v_status integer;
    v_content text;
    v_payload jsonb;
BEGIN
    SELECT * INTO v_binding FROM ai_fdw._resolve(p_server);
    SELECT status, content INTO v_status, v_content
    FROM ai_fdw._http_request('GET', v_binding.base_url || '/models',
        v_binding.api_key, NULL, NULL,
        v_binding.connect_timeout_ms, v_binding.timeout_ms, 16777216);
    IF v_status NOT BETWEEN 200 AND 299 THEN
        PERFORM ai_fdw._raise_http_error(v_status, v_content, p_server);
    END IF;
    BEGIN
        v_payload := v_content::jsonb;
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'Model API returned a non-JSON response for server %', p_server
            USING ERRCODE = '22P02';
    END;
    IF v_binding.api_key IS NOT NULL AND strpos(v_content, v_binding.api_key) > 0 THEN
        RAISE EXCEPTION 'Model API response contained credential material' USING ERRCODE = '22023';
    END IF;
    IF jsonb_typeof(v_payload->'data') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Models response is missing the data array' USING ERRCODE = '22P02';
    END IF;
    RETURN v_payload;
END;
$function$;

CREATE OR REPLACE FUNCTION ai_fdw.embeddings(p_server name, p_request jsonb)
RETURNS jsonb
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET log_min_messages = warning
SET client_min_messages = warning
AS $function$
    SELECT ai_fdw._post(p_server, '/embeddings', p_request);
$function$;

CREATE OR REPLACE FUNCTION ai_fdw.diagnostics(p_server name)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET log_min_messages = warning
SET client_min_messages = warning
AS $function$
DECLARE
    v_started timestamptz := clock_timestamp();
    v_payload jsonb;
    v_detail text;
BEGIN
    BEGIN
        v_payload := ai_fdw.models(p_server);
        RETURN jsonb_build_object(
            'server', p_server, 'ok', true,
            'model_count', jsonb_array_length(v_payload->'data'),
            'latency_ms', floor(extract(epoch from clock_timestamp() - v_started) * 1000)::integer);
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_detail = MESSAGE_TEXT;
        RETURN jsonb_build_object('server', p_server, 'ok', false, 'detail', v_detail,
            'latency_ms', floor(extract(epoch from clock_timestamp() - v_started) * 1000)::integer);
    END;
END;
$function$;

GRANT EXECUTE ON FUNCTION ai_fdw.complete(name, jsonb) TO PUBLIC;
GRANT EXECUTE ON FUNCTION ai_fdw.models(name) TO PUBLIC;
GRANT EXECUTE ON FUNCTION ai_fdw.embeddings(name, jsonb) TO PUBLIC;
GRANT EXECUTE ON FUNCTION ai_fdw.diagnostics(name) TO PUBLIC;

-- Read-only FDW handler (foreign tables). ai_fdw.so is required for transport
-- and provides the handler; both live in the same library.
DO $handler$
BEGIN
    CREATE OR REPLACE FUNCTION ai_fdw.ai_fdw_handler()
        RETURNS fdw_handler
        LANGUAGE c STRICT
        AS '$libdir/ai_fdw', 'ai_fdw_handler';
    ALTER FOREIGN DATA WRAPPER ai_fdw HANDLER ai_fdw.ai_fdw_handler;
EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'ai_fdw C handler unavailable (%); foreign tables disabled', SQLERRM;
END;
$handler$;

-- Upgrade migration for 0.1.0 secrets (no-op on fresh installs). Carry the
-- existing role restrictions; bind a secret to a server/endpoint only when the
-- binding is unambiguous (exactly one referencing server). With an ambiguous
-- binding or an empty role list the secret stays unavailable (empty allowlist
-- denies use) until an administrator reconfigures it explicitly via
-- ai_fdw.set_secret + ai_fdw.bind_secret. See docs/migration_guide.md.
DO $secret_migration$
DECLARE
    s record;
    v_servers name[];
    v_cnt integer;
BEGIN
    FOR s IN SELECT name FROM ai_fdw.secret WHERE server_name IS NULL LOOP
        SELECT array_agg(DISTINCT srv.srvname) INTO v_servers
        FROM pg_catalog.pg_user_mapping m
        JOIN pg_catalog.pg_foreign_server srv ON srv.oid = m.umserver
        WHERE EXISTS (SELECT 1 FROM pg_catalog.pg_options_to_table(m.umoptions) o
                      WHERE o.option_name = 'secret_ref' AND o.option_value = s.name);
        v_cnt := coalesce(array_length(v_servers, 1), 0);
        IF v_cnt = 1 THEN
            PERFORM ai_fdw.bind_secret(s.name, v_servers[1]);
        ELSE
            UPDATE ai_fdw.secret SET allowed_roles = '{}' WHERE name = s.name;
        END IF;
    END LOOP;
END;
$secret_migration$;
