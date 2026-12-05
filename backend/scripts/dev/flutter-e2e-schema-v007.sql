--
-- PostgreSQL database dump
--

\restrict XwuJ4QCb7rgoa0GDQO3zrbazXoep02ZoPtQnrM96K3iqN0pE4wtbv5BU22DhEMG

-- Dumped from database version 17.11
-- Dumped by pg_dump version 17.11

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
-- Name: axiora; Type: SCHEMA; Schema: -; Owner: axiora_owner
--

CREATE SCHEMA axiora;


ALTER SCHEMA axiora OWNER TO axiora_owner;

--
-- Name: check_constat_aggregate(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.check_constat_aggregate() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
DECLARE c axiora.constats%ROWTYPE; b axiora.constat_parties%ROWTYPE; k_owner text; k_id text; n integer;
BEGIN
 IF TG_TABLE_NAME = 'constats' THEN
  k_owner := NEW.owner_uid; k_id := NEW.id;
 ELSIF TG_OP = 'DELETE' THEN
  k_owner := OLD.owner_uid; k_id := OLD.constat_id;
 ELSE
  k_owner := NEW.owner_uid; k_id := NEW.constat_id;
 END IF;
 SELECT * INTO c FROM axiora.constats WHERE owner_uid = k_owner AND id = k_id;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF NOT EXISTS (SELECT 1 FROM axiora.constat_parties WHERE owner_uid = k_owner AND constat_id = k_id AND side = 'A' AND user_uid = k_owner) THEN
  RAISE EXCEPTION 'Constat requires party A' USING ERRCODE = '23514';
 END IF;
 SELECT * INTO b FROM axiora.constat_parties WHERE owner_uid = k_owner AND constat_id = k_id AND side = 'B';
 IF c.approval_status <> 'none' AND (b.user_uid IS NULL OR b.user_uid = k_owner) THEN
  RAISE EXCEPTION 'Assigned B required' USING ERRCODE = '23514';
 END IF;
 IF c.approval_status = 'accepted' AND (b.confirmed_by IS DISTINCT FROM b.user_uid OR b.confirmed_at IS NULL OR b.confirmed_revision IS DISTINCT FROM c.current_revision) THEN
  RAISE EXCEPTION 'B must confirm current revision' USING ERRCODE = '23514';
 END IF;
 IF c.approval_status = 'rejected' AND (b.rejected_by IS DISTINCT FROM b.user_uid OR b.rejected_at IS NULL) THEN
  RAISE EXCEPTION 'B rejection required' USING ERRCODE = '23514';
 END IF;
 SELECT count(*) INTO n FROM axiora.constat_corrections WHERE owner_uid = k_owner AND constat_id = k_id AND resolved_at IS NULL;
 IF (c.approval_status = 'correction' AND n <> 1) OR (c.approval_status <> 'correction' AND n <> 0) THEN
  RAISE EXCEPTION 'Correction state inconsistent' USING ERRCODE = '23514';
 END IF;
 IF EXISTS (SELECT 1 FROM axiora.constat_corrections r WHERE r.owner_uid = k_owner AND r.constat_id = k_id
  AND (r.requested_by IS DISTINCT FROM b.user_uid OR (r.resolved_by IS NOT NULL AND r.resolved_by <> k_owner))) THEN
  RAISE EXCEPTION 'Correction authors inconsistent' USING ERRCODE = '23514';
 END IF;
 IF EXISTS (SELECT 1 FROM axiora.constat_admin_decisions d WHERE d.owner_uid = k_owner AND d.constat_id = k_id
  AND (c.approval_status <> 'accepted' OR d.revision <> c.current_revision)) THEN
  RAISE EXCEPTION 'Decision requires accepted current revision' USING ERRCODE = '23514';
 END IF;
 IF c.status = 'submitted' AND NOT EXISTS (SELECT 1 FROM axiora.constat_parties a
  WHERE a.owner_uid = k_owner AND a.constat_id = k_id AND a.side = 'A'
  AND a.confirmed_at IS NOT NULL AND a.confirmed_by = k_owner AND a.confirmed_revision = c.current_revision) THEN
  RAISE EXCEPTION 'A must confirm the submitted revision' USING ERRCODE = '23514';
 END IF;
 IF c.status = 'submitted' THEN
  SELECT count(*) INTO n FROM axiora.constat_scan_links WHERE owner_uid = k_owner AND constat_id = k_id AND purpose = 'photo';
  IF n > 20 THEN RAISE EXCEPTION 'Maximum 20 photos' USING ERRCODE = '23514'; END IF;
  IF EXISTS (SELECT 1 FROM axiora.constat_scan_links l
   JOIN axiora.document_scans s ON (s.owner_uid,s.id) = (l.owner_uid,l.scan_id)
   LEFT JOIN axiora.evidence_files f ON (f.owner_uid,f.id) = (s.owner_uid,s.file_id)
   WHERE l.owner_uid = k_owner AND l.constat_id = k_id AND l.purpose = 'photo'
    AND (f.id IS NULL OR f.state <> 'ready' OR f.byte_length > 8388608)) THEN
   RAISE EXCEPTION 'Photos require durable evidence <= 8 MiB' USING ERRCODE = '23514';
  END IF;
 END IF;
 RETURN NULL;
END $$;


ALTER FUNCTION axiora.check_constat_aggregate() OWNER TO axiora_owner;

--
-- Name: guard_admin_decision(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.guard_admin_decision() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM axiora.users WHERE uid = NEW.reviewed_by AND role = 'admin' AND account_status = 'active') THEN
  RAISE EXCEPTION 'Active admin reviewer required' USING ERRCODE = '23514';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM axiora.api_idempotency WHERE id = NEW.idempotency_record_id
  AND actor_uid = NEW.reviewed_by AND owner_uid = NEW.owner_uid AND constat_id = NEW.constat_id) THEN
  RAISE EXCEPTION 'Decision idempotency record must match reviewer and constat' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;


ALTER FUNCTION axiora.guard_admin_decision() OWNER TO axiora_owner;

--
-- Name: guard_constat_transition(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.guard_constat_transition() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
BEGIN
 IF NEW.owner_uid <> OLD.owner_uid OR NEW.id <> OLD.id THEN
  RAISE EXCEPTION 'Constat identity is immutable' USING ERRCODE = '23514';
 END IF;
 IF NEW.version <> OLD.version + 1 THEN
  RAISE EXCEPTION 'Expected incremented constat version' USING ERRCODE = '23514';
 END IF;
 IF OLD.status = 'submitted' AND NEW.status <> 'submitted' THEN
  RAISE EXCEPTION 'Submitted constat cannot become draft' USING ERRCODE = '23514';
 END IF;
 IF NEW.current_revision < OLD.current_revision THEN
  RAISE EXCEPTION 'Revision cannot decrease' USING ERRCODE = '23514';
 END IF;
 IF OLD.approval_status IN ('accepted','rejected') THEN
  RAISE EXCEPTION 'Final B state is immutable' USING ERRCODE = '23514';
 END IF;
 IF NOT (NEW.approval_status = OLD.approval_status
  OR (OLD.approval_status = 'none' AND NEW.approval_status = 'pending')
  OR (OLD.approval_status = 'pending' AND NEW.approval_status IN ('accepted','rejected','correction'))
  OR (OLD.approval_status = 'correction' AND NEW.approval_status = 'pending')) THEN
  RAISE EXCEPTION 'Invalid B state transition' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;


ALTER FUNCTION axiora.guard_constat_transition() OWNER TO axiora_owner;

--
-- Name: guard_correction_resolution(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.guard_correction_resolution() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
BEGIN
 IF OLD.resolved_at IS NOT NULL THEN
  RAISE EXCEPTION 'Resolved correction is immutable' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;


ALTER FUNCTION axiora.guard_correction_resolution() OWNER TO axiora_owner;

--
-- Name: guard_evidence(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.guard_evidence() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
BEGIN
 IF (NEW.id,NEW.owner_uid,NEW.storage_provider,NEW.storage_key,NEW.sha256,NEW.byte_length,NEW.content_type,NEW.evidence_version,NEW.created_at)
 IS DISTINCT FROM (OLD.id,OLD.owner_uid,OLD.storage_provider,OLD.storage_key,OLD.sha256,OLD.byte_length,OLD.content_type,OLD.evidence_version,OLD.created_at) THEN
  RAISE EXCEPTION 'Evidence metadata is immutable' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;


ALTER FUNCTION axiora.guard_evidence() OWNER TO axiora_owner;

--
-- Name: guard_insurance_review(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.guard_insurance_review() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
BEGIN
 IF OLD.status <> 'pending' THEN RAISE EXCEPTION 'Reviewed insurance request is immutable' USING ERRCODE = '23514'; END IF;
 IF (NEW.id,NEW.user_uid,NEW.old_normalized_number,NEW.requested_normalized_number,NEW.created_at)
 IS DISTINCT FROM (OLD.id,OLD.user_uid,OLD.old_normalized_number,OLD.requested_normalized_number,OLD.created_at) THEN
  RAISE EXCEPTION 'Insurance request identity is immutable' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;


ALTER FUNCTION axiora.guard_insurance_review() OWNER TO axiora_owner;

--
-- Name: guard_scan_file(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.guard_scan_file() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
BEGIN
 IF (NEW.owner_uid,NEW.id) IS DISTINCT FROM (OLD.owner_uid,OLD.id)
 OR (OLD.file_id IS NOT NULL AND NEW.file_id IS DISTINCT FROM OLD.file_id) THEN
  RAISE EXCEPTION 'Scan identity and registered file are immutable; create a new scan' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;


ALTER FUNCTION axiora.guard_scan_file() OWNER TO axiora_owner;

--
-- Name: immutable_row(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.immutable_row() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
BEGIN
 RAISE EXCEPTION 'Immutable history: %', TG_TABLE_NAME USING ERRCODE = '23514';
END $$;


ALTER FUNCTION axiora.immutable_row() OWNER TO axiora_owner;

--
-- Name: lock_constat_parent(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.lock_constat_parent() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
DECLARE k record;
BEGIN
 IF TG_OP = 'DELETE' THEN k := OLD; ELSE k := NEW; END IF;
 PERFORM 1 FROM axiora.constats WHERE owner_uid = k.owner_uid AND id = k.constat_id FOR UPDATE;
 IF TG_OP = 'UPDATE' AND (NEW.owner_uid,NEW.constat_id) IS DISTINCT FROM (OLD.owner_uid,OLD.constat_id) THEN
  RAISE EXCEPTION 'Aggregate identity is immutable' USING ERRCODE = '23514';
 END IF;
 IF TG_TABLE_NAME <> 'constat_admin_decisions' AND EXISTS (
  SELECT 1 FROM axiora.constats WHERE owner_uid = k.owner_uid AND id = k.constat_id AND approval_status IN ('accepted','rejected')) THEN
  -- Acceptance itself may set B markers in the same transaction: write children before the parent transition.
  RAISE EXCEPTION 'Final constat children are immutable; write B confirmation before acceptance' USING ERRCODE = '23514';
 END IF;
 IF TG_OP = 'DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
END $$;


ALTER FUNCTION axiora.lock_constat_parent() OWNER TO axiora_owner;

--
-- Name: touch_updated_at(); Type: FUNCTION; Schema: axiora; Owner: axiora_owner
--

CREATE FUNCTION axiora.touch_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO 'pg_catalog', 'axiora'
    AS $$
BEGIN
 NEW.created_at := OLD.created_at;
 NEW.updated_at := clock_timestamp();
 RETURN NEW;
END $$;


ALTER FUNCTION axiora.touch_updated_at() OWNER TO axiora_owner;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: constat_admin_decisions; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.constat_admin_decisions (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    revision integer NOT NULL,
    decision text NOT NULL,
    comment text,
    reviewed_by text NOT NULL,
    reviewed_at timestamp with time zone NOT NULL,
    idempotency_record_id uuid NOT NULL,
    CONSTRAINT constat_admin_decisions_check CHECK (((decision <> 'rejected'::text) OR ((comment IS NOT NULL) AND (length(btrim(comment)) > 0)))),
    CONSTRAINT constat_admin_decisions_decision_check CHECK ((decision = ANY (ARRAY['approved'::text, 'rejected'::text])))
);


ALTER TABLE axiora.constat_admin_decisions OWNER TO axiora_owner;

--
-- Name: constat_parties; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.constat_parties (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    side text NOT NULL,
    user_uid text,
    profile_owner_uid text,
    driver_profile_id text,
    vehicle_profile_id text,
    insurance_profile_id text,
    driver_snapshot jsonb,
    vehicle_snapshot jsonb,
    insurance_snapshot jsonb,
    target_insurance_snapshot jsonb,
    confirmed_insurance_snapshot jsonb,
    completed_at timestamp with time zone,
    confirmed_at timestamp with time zone,
    rejected_at timestamp with time zone,
    reconfirmed_at timestamp with time zone,
    completed_by text,
    confirmed_by text,
    rejected_by text,
    confirmed_revision integer,
    rejection_reason text,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT constat_parties_check CHECK ((((side = 'A'::text) AND (user_uid IS NOT NULL) AND (user_uid = owner_uid)) OR ((side = 'B'::text) AND ((user_uid IS NULL) OR (user_uid <> owner_uid))))),
    CONSTRAINT constat_parties_check1 CHECK (((profile_owner_uid IS NULL) OR ((user_uid IS NOT NULL) AND (profile_owner_uid = user_uid)))),
    CONSTRAINT constat_parties_check2 CHECK (((num_nonnulls(driver_profile_id, vehicle_profile_id, insurance_profile_id) = 0) OR (profile_owner_uid IS NOT NULL))),
    CONSTRAINT constat_parties_check3 CHECK ((((completed_at IS NULL) AND (completed_by IS NULL)) OR ((completed_at IS NOT NULL) AND (completed_by IS NOT NULL) AND (user_uid IS NOT NULL) AND (completed_by = user_uid)))),
    CONSTRAINT constat_parties_check4 CHECK ((((confirmed_at IS NULL) AND (confirmed_by IS NULL) AND (confirmed_revision IS NULL)) OR ((confirmed_at IS NOT NULL) AND (confirmed_by IS NOT NULL) AND (confirmed_revision IS NOT NULL) AND (user_uid IS NOT NULL) AND (confirmed_by = user_uid)))),
    CONSTRAINT constat_parties_check5 CHECK ((((rejected_at IS NULL) AND (rejected_by IS NULL) AND (rejection_reason IS NULL)) OR ((rejected_at IS NOT NULL) AND (rejected_by IS NOT NULL) AND (user_uid IS NOT NULL) AND (rejected_by = user_uid) AND (rejection_reason IS NOT NULL) AND (length(btrim(rejection_reason)) > 0)))),
    CONSTRAINT constat_parties_check6 CHECK (((confirmed_at IS NULL) OR (rejected_at IS NULL))),
    CONSTRAINT constat_parties_side_check CHECK ((side = ANY (ARRAY['A'::text, 'B'::text])))
);


ALTER TABLE axiora.constat_parties OWNER TO axiora_owner;

--
-- Name: constats; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.constats (
    owner_uid text NOT NULL,
    id text NOT NULL,
    reference_number text,
    client_request_id text,
    status text DEFAULT 'draft'::text NOT NULL,
    approval_status text DEFAULT 'none'::text NOT NULL,
    accident_at timestamp with time zone,
    accident_location text,
    accident_description text,
    notes text,
    latitude double precision,
    longitude double precision,
    is_auto_filled boolean DEFAULT false NOT NULL,
    submitted_at timestamp with time zone,
    approval_requested_at timestamp with time zone,
    approval_responded_at timestamp with time zone,
    approval_response text,
    target_insurance_number text,
    version integer DEFAULT 1 NOT NULL,
    current_revision integer DEFAULT 0 NOT NULL,
    schema_version integer DEFAULT 1 NOT NULL,
    extracted_entities jsonb,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT constats_approval_response_check CHECK ((approval_response = ANY (ARRAY['accepted'::text, 'rejected'::text]))),
    CONSTRAINT constats_approval_status_check CHECK ((approval_status = ANY (ARRAY['none'::text, 'pending'::text, 'accepted'::text, 'rejected'::text, 'correction'::text]))),
    CONSTRAINT constats_check CHECK ((((latitude IS NULL) AND (longitude IS NULL)) OR ((latitude IS NOT NULL) AND (longitude IS NOT NULL) AND ((latitude >= ('-90'::integer)::double precision) AND (latitude <= (90)::double precision)) AND ((longitude >= ('-180'::integer)::double precision) AND (longitude <= (180)::double precision))))),
    CONSTRAINT constats_check1 CHECK ((((status = 'draft'::text) AND (approval_status = 'none'::text) AND (submitted_at IS NULL)) OR ((status = 'submitted'::text) AND (submitted_at IS NOT NULL) AND (client_request_id IS NOT NULL) AND (length(btrim(client_request_id)) > 0) AND (current_revision > 0)))),
    CONSTRAINT constats_check2 CHECK ((((approval_status = ANY (ARRAY['none'::text, 'pending'::text, 'correction'::text])) AND (approval_response IS NULL) AND (approval_responded_at IS NULL)) OR ((approval_status = ANY (ARRAY['accepted'::text, 'rejected'::text])) AND (approval_response IS NOT NULL) AND (approval_response = approval_status) AND (approval_responded_at IS NOT NULL)))),
    CONSTRAINT constats_current_revision_check CHECK ((current_revision >= 0)),
    CONSTRAINT constats_extracted_entities_check CHECK (((extracted_entities IS NULL) OR (jsonb_typeof(extracted_entities) = 'array'::text))),
    CONSTRAINT constats_schema_version_check CHECK ((schema_version > 0)),
    CONSTRAINT constats_status_check CHECK ((status = ANY (ARRAY['draft'::text, 'submitted'::text]))),
    CONSTRAINT constats_version_check CHECK ((version > 0))
);


ALTER TABLE axiora.constats OWNER TO axiora_owner;

--
-- Name: admin_constat_queue; Type: VIEW; Schema: axiora; Owner: axiora_owner
--

CREATE VIEW axiora.admin_constat_queue AS
 SELECT c.owner_uid,
    c.id,
    c.reference_number,
    c.client_request_id,
    c.status,
    c.approval_status,
    c.accident_at,
    c.accident_location,
    c.accident_description,
    c.notes,
    c.latitude,
    c.longitude,
    c.is_auto_filled,
    c.submitted_at,
    c.approval_requested_at,
    c.approval_responded_at,
    c.approval_response,
    c.target_insurance_number,
    c.version,
    c.current_revision,
    c.schema_version,
    c.extracted_entities,
    c.created_at,
    c.updated_at,
    b.user_uid AS approver_uid,
    b.confirmed_at,
    b.confirmed_revision,
    d.decision AS admin_review_status,
    d.comment AS admin_review_comment,
    d.reviewed_by,
    d.reviewed_at,
    ((('users/'::text || c.owner_uid) || '/constats/'::text) || c.id) AS source_master_path
   FROM ((axiora.constats c
     JOIN axiora.constat_parties b ON (((b.owner_uid = c.owner_uid) AND (b.constat_id = c.id) AND (b.side = 'B'::text))))
     LEFT JOIN axiora.constat_admin_decisions d ON (((d.owner_uid = c.owner_uid) AND (d.constat_id = c.id))))
  WHERE ((c.status = 'submitted'::text) AND (c.approval_status = 'accepted'::text) AND (b.confirmed_revision = c.current_revision));


ALTER VIEW axiora.admin_constat_queue OWNER TO axiora_owner;

--
-- Name: admin_mfa_factors; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.admin_mfa_factors (
    id uuid NOT NULL,
    user_uid text NOT NULL,
    secret_ciphertext bytea NOT NULL,
    key_version text NOT NULL,
    confirmed_at timestamp with time zone,
    revoked_at timestamp with time zone,
    last_accepted_step bigint,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT admin_mfa_factors_last_accepted_step_check CHECK ((last_accepted_step >= 0))
);


ALTER TABLE axiora.admin_mfa_factors OWNER TO axiora_owner;

--
-- Name: admin_mfa_recovery_codes; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.admin_mfa_recovery_codes (
    factor_id uuid NOT NULL,
    id uuid NOT NULL,
    code_hash text NOT NULL,
    used_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);


ALTER TABLE axiora.admin_mfa_recovery_codes OWNER TO axiora_owner;

--
-- Name: ai_analyses; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.ai_analyses (
    id uuid NOT NULL,
    owner_uid text NOT NULL,
    scan_id text NOT NULL,
    kind text NOT NULL,
    request_id text,
    status text NOT NULL,
    engine text,
    model_name text,
    model_version text,
    contract_version text NOT NULL,
    confidence numeric,
    confidence_scale text,
    quality_score numeric,
    quality_scale text,
    processing_ms integer,
    raw_text text,
    extracted_fields jsonb DEFAULT '{}'::jsonb NOT NULL,
    field_confidence jsonb DEFAULT '{}'::jsonb NOT NULL,
    warnings jsonb DEFAULT '[]'::jsonb NOT NULL,
    result jsonb DEFAULT '{}'::jsonb NOT NULL,
    error_code text,
    started_at timestamp with time zone,
    completed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT ai_analyses_check CHECK (((confidence IS NULL) OR ((confidence_scale IS NOT NULL) AND (confidence >= (0)::numeric) AND (confidence <= (
CASE confidence_scale
    WHEN 'fraction'::text THEN 1
    ELSE 100
END)::numeric)))),
    CONSTRAINT ai_analyses_check1 CHECK (((quality_score IS NULL) OR ((quality_scale IS NOT NULL) AND (quality_score >= (0)::numeric) AND (quality_score <= (
CASE quality_scale
    WHEN 'fraction'::text THEN 1
    ELSE 100
END)::numeric)))),
    CONSTRAINT ai_analyses_check2 CHECK ((completed_at >= started_at)),
    CONSTRAINT ai_analyses_confidence_scale_check CHECK ((confidence_scale = ANY (ARRAY['fraction'::text, 'percent'::text]))),
    CONSTRAINT ai_analyses_extracted_fields_check CHECK ((jsonb_typeof(extracted_fields) = 'object'::text)),
    CONSTRAINT ai_analyses_field_confidence_check CHECK ((jsonb_typeof(field_confidence) = 'object'::text)),
    CONSTRAINT ai_analyses_kind_check CHECK ((kind = ANY (ARRAY['document'::text, 'damage'::text]))),
    CONSTRAINT ai_analyses_processing_ms_check CHECK ((processing_ms >= 0)),
    CONSTRAINT ai_analyses_quality_scale_check CHECK ((quality_scale = ANY (ARRAY['fraction'::text, 'percent'::text]))),
    CONSTRAINT ai_analyses_result_check CHECK ((jsonb_typeof(result) = 'object'::text)),
    CONSTRAINT ai_analyses_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'processing'::text, 'completed'::text, 'failed'::text]))),
    CONSTRAINT ai_analyses_warnings_check CHECK ((jsonb_typeof(warnings) = 'array'::text))
);


ALTER TABLE axiora.ai_analyses OWNER TO axiora_owner;

--
-- Name: api_idempotency; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.api_idempotency (
    id uuid NOT NULL,
    actor_uid text NOT NULL,
    operation text NOT NULL,
    request_key text NOT NULL,
    request_sha256 text NOT NULL,
    owner_uid text,
    constat_id text,
    response_status integer NOT NULL,
    response_body jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    expires_at timestamp with time zone,
    CONSTRAINT api_idempotency_check CHECK (((length(btrim(operation)) > 0) AND (length(btrim(request_key)) > 0))),
    CONSTRAINT api_idempotency_request_sha256_check CHECK ((request_sha256 ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT api_idempotency_response_status_check CHECK (((response_status >= 100) AND (response_status <= 599)))
);


ALTER TABLE axiora.api_idempotency OWNER TO axiora_owner;

--
-- Name: auth_action_tokens; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.auth_action_tokens (
    id uuid NOT NULL,
    user_uid text NOT NULL,
    purpose text NOT NULL,
    token_hash text NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    consumed_at timestamp with time zone,
    CONSTRAINT auth_action_tokens_check CHECK ((expires_at > created_at)),
    CONSTRAINT auth_action_tokens_purpose_check CHECK ((purpose = ANY (ARRAY['verify_email'::text, 'reset_password'::text])))
);


ALTER TABLE axiora.auth_action_tokens OWNER TO axiora_owner;

--
-- Name: auth_credentials; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.auth_credentials (
    user_uid text NOT NULL,
    password_hash text NOT NULL,
    password_changed_at timestamp with time zone NOT NULL,
    CONSTRAINT auth_credentials_password_hash_check CHECK ((password_hash ~~ '$argon2id$%'::text))
);


ALTER TABLE axiora.auth_credentials OWNER TO axiora_owner;

--
-- Name: auth_sessions; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.auth_sessions (
    id uuid NOT NULL,
    user_uid text NOT NULL,
    refresh_hash text NOT NULL,
    family_id uuid NOT NULL,
    replaced_by uuid,
    expires_at timestamp with time zone NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    revoked_at timestamp with time zone,
    mfa_verified_at timestamp with time zone,
    auth_time timestamp with time zone,
    auth_version integer NOT NULL,
    CONSTRAINT auth_sessions_auth_version_check CHECK ((auth_version > 0)),
    CONSTRAINT auth_sessions_check CHECK (((replaced_by IS NULL) OR (replaced_by <> id))),
    CONSTRAINT auth_sessions_check1 CHECK ((expires_at > created_at))
);


ALTER TABLE axiora.auth_sessions OWNER TO axiora_owner;

--
-- Name: circumstances; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.circumstances (
    code text NOT NULL,
    sort_order integer NOT NULL,
    label_fr text NOT NULL,
    CONSTRAINT circumstances_sort_order_check CHECK (((sort_order >= 1) AND (sort_order <= 17)))
);


ALTER TABLE axiora.circumstances OWNER TO axiora_owner;

--
-- Name: constat_corrections; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.constat_corrections (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    id text NOT NULL,
    cycle integer NOT NULL,
    requested_by text NOT NULL,
    reason text NOT NULL,
    requested_at timestamp with time zone NOT NULL,
    resolved_by text,
    resolved_at timestamp with time zone,
    base_revision integer NOT NULL,
    resolved_revision integer,
    CONSTRAINT constat_corrections_check CHECK ((((resolved_at IS NULL) AND (resolved_by IS NULL) AND (resolved_revision IS NULL)) OR ((resolved_at IS NOT NULL) AND (resolved_by IS NOT NULL) AND (resolved_revision IS NOT NULL) AND (resolved_at >= requested_at) AND (resolved_revision > base_revision)))),
    CONSTRAINT constat_corrections_cycle_check CHECK ((cycle > 0)),
    CONSTRAINT constat_corrections_reason_check CHECK ((length(btrim(reason)) > 0))
);


ALTER TABLE axiora.constat_corrections OWNER TO axiora_owner;

--
-- Name: constat_party_circumstances; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.constat_party_circumstances (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    side text NOT NULL,
    circumstance_code text NOT NULL
);


ALTER TABLE axiora.constat_party_circumstances OWNER TO axiora_owner;

--
-- Name: constat_revisions; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.constat_revisions (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    revision integer NOT NULL,
    content jsonb NOT NULL,
    schema_version integer NOT NULL,
    content_sha256 text NOT NULL,
    created_by text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT constat_revisions_content_check CHECK ((jsonb_typeof(content) = 'object'::text)),
    CONSTRAINT constat_revisions_content_sha256_check CHECK ((content_sha256 ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT constat_revisions_revision_check CHECK ((revision >= 0)),
    CONSTRAINT constat_revisions_schema_version_check CHECK ((schema_version > 0))
);


ALTER TABLE axiora.constat_revisions OWNER TO axiora_owner;

--
-- Name: constat_scan_links; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.constat_scan_links (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    scan_id text NOT NULL,
    purpose text NOT NULL,
    "position" integer NOT NULL,
    linked_revision integer NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT constat_scan_links_position_check CHECK (("position" >= 0)),
    CONSTRAINT constat_scan_links_purpose_check CHECK ((purpose = ANY (ARRAY['photo'::text, 'supporting_document'::text])))
);


ALTER TABLE axiora.constat_scan_links OWNER TO axiora_owner;

--
-- Name: constat_witnesses; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.constat_witnesses (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    "position" integer NOT NULL,
    name text,
    address text,
    phone_number text,
    passenger_of text DEFAULT 'none'::text NOT NULL,
    CONSTRAINT constat_witnesses_passenger_of_check CHECK ((passenger_of = ANY (ARRAY['none'::text, 'A'::text, 'B'::text]))),
    CONSTRAINT constat_witnesses_position_check CHECK (("position" >= 0))
);


ALTER TABLE axiora.constat_witnesses OWNER TO axiora_owner;

--
-- Name: document_scans; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.document_scans (
    owner_uid text NOT NULL,
    id text NOT NULL,
    scan_type text NOT NULL,
    processing_status text DEFAULT 'pending'::text NOT NULL,
    upload_status text DEFAULT 'local'::text NOT NULL,
    source text,
    notes text,
    error_code text,
    processed_at timestamp with time zone,
    file_id uuid,
    legacy_file_url text,
    legacy_thumbnail_url text,
    legacy_cloudinary_public_id text,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT document_scans_id_check CHECK ((length(btrim(id)) > 0)),
    CONSTRAINT document_scans_processing_status_check CHECK ((processing_status = ANY (ARRAY['pending'::text, 'processing'::text, 'completed'::text, 'failed'::text]))),
    CONSTRAINT document_scans_scan_type_check CHECK ((scan_type = ANY (ARRAY['insurance'::text, 'carte_grise'::text, 'driver_license'::text, 'vehicle_photo'::text, 'other'::text]))),
    CONSTRAINT document_scans_upload_status_check CHECK ((upload_status = ANY (ARRAY['local'::text, 'uploading'::text, 'uploaded'::text, 'failed'::text])))
);


ALTER TABLE axiora.document_scans OWNER TO axiora_owner;

--
-- Name: driver_profiles; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.driver_profiles (
    owner_uid text NOT NULL,
    id text NOT NULL,
    full_name text,
    first_name text,
    last_name text,
    license_number text,
    birth_place text,
    national_id text,
    phone_number text,
    address text,
    license_category text,
    date_of_birth date,
    license_issue_date date,
    license_expiry_date date,
    document_scan_id text,
    verification_status text DEFAULT 'unverified'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT driver_profiles_check CHECK ((license_expiry_date >= license_issue_date)),
    CONSTRAINT driver_profiles_verification_status_check CHECK ((verification_status = ANY (ARRAY['unverified'::text, 'extracted'::text, 'confirmed'::text])))
);


ALTER TABLE axiora.driver_profiles OWNER TO axiora_owner;

--
-- Name: evidence_files; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.evidence_files (
    id uuid NOT NULL,
    owner_uid text NOT NULL,
    storage_provider text NOT NULL,
    storage_key text NOT NULL,
    sha256 text NOT NULL,
    byte_length bigint NOT NULL,
    content_type text NOT NULL,
    evidence_version integer NOT NULL,
    state text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT evidence_files_byte_length_check CHECK ((byte_length > 0)),
    CONSTRAINT evidence_files_evidence_version_check CHECK ((evidence_version > 0)),
    CONSTRAINT evidence_files_sha256_check CHECK ((sha256 ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT evidence_files_state_check CHECK ((state = ANY (ARRAY['staging'::text, 'ready'::text, 'quarantined'::text]))),
    CONSTRAINT evidence_files_storage_key_check CHECK ((length(btrim(storage_key)) > 0)),
    CONSTRAINT evidence_files_storage_provider_check CHECK ((storage_provider = ANY (ARRAY['local'::text, 'firebase'::text, 'legacy'::text])))
);


ALTER TABLE axiora.evidence_files OWNER TO axiora_owner;

--
-- Name: insurance_change_requests; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.insurance_change_requests (
    id text NOT NULL,
    user_uid text NOT NULL,
    old_normalized_number text NOT NULL,
    requested_normalized_number text NOT NULL,
    user_email_snapshot text,
    user_full_name_snapshot text,
    reason text,
    status text DEFAULT 'pending'::text NOT NULL,
    reviewed_by text,
    reviewed_at timestamp with time zone,
    admin_comment text,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT insurance_change_requests_check CHECK ((((status = 'pending'::text) AND (reviewed_by IS NULL) AND (reviewed_at IS NULL)) OR ((status <> 'pending'::text) AND (reviewed_by IS NOT NULL) AND (reviewed_at IS NOT NULL)))),
    CONSTRAINT insurance_change_requests_requested_normalized_number_check CHECK ((length(btrim(requested_normalized_number)) > 0)),
    CONSTRAINT insurance_change_requests_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text])))
);


ALTER TABLE axiora.insurance_change_requests OWNER TO axiora_owner;

--
-- Name: insurance_profiles; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.insurance_profiles (
    owner_uid text NOT NULL,
    id text NOT NULL,
    contract_number text,
    company_name text,
    attestation_number text,
    company_code text,
    insured_full_name text,
    insured_address text,
    contract_type text,
    usage text,
    intermediary_number text,
    class_number text,
    start_date date,
    end_date date,
    issue_date date,
    issue_time text,
    issue_place text,
    agency text,
    assistance_name text,
    assistance_phone text,
    assistance_whatsapp text,
    vehicle_make text,
    vehicle_model_or_type text,
    vehicle_serial_number text,
    vehicle_registration text,
    fiscal_power text,
    engine_capacity text,
    remarks text,
    document_scan_id text,
    verification_status text DEFAULT 'unverified'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT insurance_profiles_check CHECK ((end_date >= start_date)),
    CONSTRAINT insurance_profiles_verification_status_check CHECK ((verification_status = ANY (ARRAY['unverified'::text, 'extracted'::text, 'confirmed'::text])))
);


ALTER TABLE axiora.insurance_profiles OWNER TO axiora_owner;

--
-- Name: insurance_user_links; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.insurance_user_links (
    normalized_number text NOT NULL,
    original_number text,
    owner_uid text NOT NULL,
    status text NOT NULL,
    replaced_by text,
    changed_by_request_id text,
    changed_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT insurance_user_links_check CHECK ((((status = 'active'::text) AND (replaced_by IS NULL) AND (changed_at IS NULL) AND (changed_by_request_id IS NULL)) OR ((status = 'changed'::text) AND (replaced_by IS NOT NULL) AND (changed_at IS NOT NULL) AND (changed_by_request_id IS NOT NULL)))),
    CONSTRAINT insurance_user_links_check1 CHECK (((replaced_by IS NULL) OR (replaced_by <> normalized_number))),
    CONSTRAINT insurance_user_links_normalized_number_check CHECK ((length(btrim(normalized_number)) > 0)),
    CONSTRAINT insurance_user_links_status_check CHECK ((status = ANY (ARRAY['active'::text, 'changed'::text])))
);


ALTER TABLE axiora.insurance_user_links OWNER TO axiora_owner;

--
-- Name: notifications; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.notifications (
    recipient_uid text NOT NULL,
    id text NOT NULL,
    type text NOT NULL,
    title text NOT NULL,
    body text NOT NULL,
    owner_uid text,
    constat_id text,
    insurance_request_id text,
    event_id uuid,
    cycle integer,
    read_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT notifications_cycle_check CHECK ((cycle > 0))
);


ALTER TABLE axiora.notifications OWNER TO axiora_owner;

--
-- Name: official_form_parties; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.official_form_parties (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    side text NOT NULL,
    driver_first_name text,
    driver_last_name text,
    driver_full_name text,
    driver_address text,
    license_number text,
    license_issue_date date,
    insured_first_name text,
    insured_last_name text,
    insured_address text,
    insured_phone_number text,
    insured_profession text,
    plate_number text,
    brand text,
    vehicle_type_or_model text,
    coming_from text,
    going_to text,
    company_name text,
    insurance_number text,
    agency text,
    insurance_valid_from date,
    insurance_valid_to date,
    initial_impact_x double precision,
    initial_impact_y double precision,
    apparent_damage text,
    observations text,
    signature jsonb DEFAULT '[]'::jsonb NOT NULL,
    owner_details jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT official_form_parties_check CHECK ((insurance_valid_to >= insurance_valid_from)),
    CONSTRAINT official_form_parties_check1 CHECK ((((initial_impact_x IS NULL) AND (initial_impact_y IS NULL)) OR ((initial_impact_x IS NOT NULL) AND (initial_impact_y IS NOT NULL) AND ((initial_impact_x >= (0)::double precision) AND (initial_impact_x <= (1)::double precision)) AND ((initial_impact_y >= (0)::double precision) AND (initial_impact_y <= (1)::double precision))))),
    CONSTRAINT official_form_parties_owner_details_check CHECK ((jsonb_typeof(owner_details) = 'object'::text)),
    CONSTRAINT official_form_parties_signature_check CHECK ((jsonb_typeof(signature) = 'array'::text))
);


ALTER TABLE axiora.official_form_parties OWNER TO axiora_owner;

--
-- Name: official_forms; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.official_forms (
    owner_uid text NOT NULL,
    constat_id text NOT NULL,
    schema_version integer NOT NULL,
    has_injuries boolean DEFAULT false NOT NULL,
    has_other_material_damage boolean DEFAULT false NOT NULL,
    sketch jsonb DEFAULT '[]'::jsonb NOT NULL,
    complementary jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT official_forms_complementary_check CHECK ((jsonb_typeof(complementary) = 'object'::text)),
    CONSTRAINT official_forms_schema_version_check CHECK ((schema_version > 0)),
    CONSTRAINT official_forms_sketch_check CHECK ((jsonb_typeof(sketch) = 'array'::text))
);


ALTER TABLE axiora.official_forms OWNER TO axiora_owner;

--
-- Name: outbox_events; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.outbox_events (
    id uuid NOT NULL,
    deduplication_key text NOT NULL,
    event_type text NOT NULL,
    payload jsonb NOT NULL,
    status text DEFAULT 'pending'::text NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    available_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    lease_until timestamp with time zone,
    completed_at timestamp with time zone,
    last_error_code text,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT outbox_events_attempts_check CHECK ((attempts >= 0)),
    CONSTRAINT outbox_events_check CHECK (((status = 'processing'::text) = (lease_until IS NOT NULL))),
    CONSTRAINT outbox_events_check1 CHECK (((status = 'completed'::text) = (completed_at IS NOT NULL))),
    CONSTRAINT outbox_events_payload_check CHECK ((jsonb_typeof(payload) = 'object'::text)),
    CONSTRAINT outbox_events_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'processing'::text, 'completed'::text, 'failed'::text])))
);


ALTER TABLE axiora.outbox_events OWNER TO axiora_owner;

--
-- Name: scan_profile_links; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.scan_profile_links (
    owner_uid text NOT NULL,
    scan_id text NOT NULL,
    driver_profile_id text,
    vehicle_profile_id text,
    insurance_profile_id text,
    CONSTRAINT scan_profile_links_check CHECK ((num_nonnulls(driver_profile_id, vehicle_profile_id, insurance_profile_id) = 1))
);


ALTER TABLE axiora.scan_profile_links OWNER TO axiora_owner;

--
-- Name: schema_migrations; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.schema_migrations (
    version integer NOT NULL,
    filename text NOT NULL,
    sha256 text NOT NULL,
    applied_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    applied_by text DEFAULT SESSION_USER NOT NULL,
    CONSTRAINT schema_migrations_sha256_check CHECK ((sha256 ~ '^[0-9a-f]{64}$'::text))
);


ALTER TABLE axiora.schema_migrations OWNER TO axiora_owner;

--
-- Name: user_primary_profiles; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.user_primary_profiles (
    owner_uid text NOT NULL,
    driver_profile_id text,
    vehicle_profile_id text,
    insurance_profile_id text,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);


ALTER TABLE axiora.user_primary_profiles OWNER TO axiora_owner;

--
-- Name: users; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.users (
    uid text NOT NULL,
    email text,
    email_normalized text,
    email_verified_at timestamp with time zone,
    first_name text,
    last_name text,
    full_name text,
    phone text,
    preferred_language text,
    role text DEFAULT 'user'::text NOT NULL,
    account_status text DEFAULT 'active'::text NOT NULL,
    auth_version integer DEFAULT 1 NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT users_account_status_check CHECK ((account_status = ANY (ARRAY['active'::text, 'disabled'::text]))),
    CONSTRAINT users_auth_version_check CHECK ((auth_version > 0)),
    CONSTRAINT users_email_normalized_check CHECK (((email_normalized IS NULL) OR (length(btrim(email_normalized)) > 0))),
    CONSTRAINT users_role_check CHECK ((role = ANY (ARRAY['user'::text, 'admin'::text]))),
    CONSTRAINT users_uid_check CHECK ((length(btrim(uid)) > 0))
);


ALTER TABLE axiora.users OWNER TO axiora_owner;

--
-- Name: vehicle_profiles; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.vehicle_profiles (
    owner_uid text NOT NULL,
    id text NOT NULL,
    insurance_profile_id text,
    plate_number text,
    vin text,
    brand text,
    model text,
    color text,
    first_registration_date date,
    document_scan_id text,
    verification_status text DEFAULT 'unverified'::text NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    updated_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT vehicle_profiles_verification_status_check CHECK ((verification_status = ANY (ARRAY['unverified'::text, 'extracted'::text, 'confirmed'::text])))
);


ALTER TABLE axiora.vehicle_profiles OWNER TO axiora_owner;

--
-- Name: workflow_events; Type: TABLE; Schema: axiora; Owner: axiora_owner
--

CREATE TABLE axiora.workflow_events (
    id uuid NOT NULL,
    owner_uid text,
    constat_id text,
    insurance_request_id text,
    actor_uid text,
    event_type text NOT NULL,
    aggregate_version integer NOT NULL,
    from_state text,
    to_state text,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT workflow_events_aggregate_version_check CHECK ((aggregate_version > 0)),
    CONSTRAINT workflow_events_metadata_check CHECK ((jsonb_typeof(metadata) = 'object'::text))
);


ALTER TABLE axiora.workflow_events OWNER TO axiora_owner;

--
-- Name: admin_mfa_factors admin_mfa_factors_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.admin_mfa_factors
    ADD CONSTRAINT admin_mfa_factors_pkey PRIMARY KEY (id);


--
-- Name: admin_mfa_recovery_codes admin_mfa_recovery_codes_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.admin_mfa_recovery_codes
    ADD CONSTRAINT admin_mfa_recovery_codes_pkey PRIMARY KEY (factor_id, id);


--
-- Name: ai_analyses ai_analyses_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.ai_analyses
    ADD CONSTRAINT ai_analyses_pkey PRIMARY KEY (id);


--
-- Name: api_idempotency api_idempotency_actor_uid_operation_request_key_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.api_idempotency
    ADD CONSTRAINT api_idempotency_actor_uid_operation_request_key_key UNIQUE (actor_uid, operation, request_key);


--
-- Name: api_idempotency api_idempotency_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.api_idempotency
    ADD CONSTRAINT api_idempotency_pkey PRIMARY KEY (id);


--
-- Name: auth_action_tokens auth_action_tokens_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_action_tokens
    ADD CONSTRAINT auth_action_tokens_pkey PRIMARY KEY (id);


--
-- Name: auth_action_tokens auth_action_tokens_token_hash_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_action_tokens
    ADD CONSTRAINT auth_action_tokens_token_hash_key UNIQUE (token_hash);


--
-- Name: auth_credentials auth_credentials_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_credentials
    ADD CONSTRAINT auth_credentials_pkey PRIMARY KEY (user_uid);


--
-- Name: auth_sessions auth_sessions_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_sessions
    ADD CONSTRAINT auth_sessions_pkey PRIMARY KEY (id);


--
-- Name: auth_sessions auth_sessions_refresh_hash_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_sessions
    ADD CONSTRAINT auth_sessions_refresh_hash_key UNIQUE (refresh_hash);


--
-- Name: auth_sessions auth_sessions_user_uid_id_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_sessions
    ADD CONSTRAINT auth_sessions_user_uid_id_key UNIQUE (user_uid, id);


--
-- Name: circumstances circumstances_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.circumstances
    ADD CONSTRAINT circumstances_pkey PRIMARY KEY (code);


--
-- Name: circumstances circumstances_sort_order_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.circumstances
    ADD CONSTRAINT circumstances_sort_order_key UNIQUE (sort_order);


--
-- Name: constat_admin_decisions constat_admin_decisions_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_admin_decisions
    ADD CONSTRAINT constat_admin_decisions_pkey PRIMARY KEY (owner_uid, constat_id);


--
-- Name: constat_corrections constat_corrections_owner_uid_constat_id_cycle_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_corrections
    ADD CONSTRAINT constat_corrections_owner_uid_constat_id_cycle_key UNIQUE (owner_uid, constat_id, cycle);


--
-- Name: constat_corrections constat_corrections_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_corrections
    ADD CONSTRAINT constat_corrections_pkey PRIMARY KEY (owner_uid, constat_id, id);


--
-- Name: constat_parties constat_parties_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_pkey PRIMARY KEY (owner_uid, constat_id, side);


--
-- Name: constat_party_circumstances constat_party_circumstances_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_party_circumstances
    ADD CONSTRAINT constat_party_circumstances_pkey PRIMARY KEY (owner_uid, constat_id, side, circumstance_code);


--
-- Name: constat_revisions constat_revisions_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_revisions
    ADD CONSTRAINT constat_revisions_pkey PRIMARY KEY (owner_uid, constat_id, revision);


--
-- Name: constat_scan_links constat_scan_links_owner_uid_constat_id_purpose_position_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_scan_links
    ADD CONSTRAINT constat_scan_links_owner_uid_constat_id_purpose_position_key UNIQUE (owner_uid, constat_id, purpose, "position");


--
-- Name: constat_scan_links constat_scan_links_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_scan_links
    ADD CONSTRAINT constat_scan_links_pkey PRIMARY KEY (owner_uid, constat_id, scan_id, purpose);


--
-- Name: constat_witnesses constat_witnesses_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_witnesses
    ADD CONSTRAINT constat_witnesses_pkey PRIMARY KEY (owner_uid, constat_id, "position");


--
-- Name: constats constats_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constats
    ADD CONSTRAINT constats_pkey PRIMARY KEY (owner_uid, id);


--
-- Name: document_scans document_scans_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.document_scans
    ADD CONSTRAINT document_scans_pkey PRIMARY KEY (owner_uid, id);


--
-- Name: driver_profiles driver_profiles_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.driver_profiles
    ADD CONSTRAINT driver_profiles_pkey PRIMARY KEY (owner_uid, id);


--
-- Name: evidence_files evidence_files_owner_uid_id_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.evidence_files
    ADD CONSTRAINT evidence_files_owner_uid_id_key UNIQUE (owner_uid, id);


--
-- Name: evidence_files evidence_files_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.evidence_files
    ADD CONSTRAINT evidence_files_pkey PRIMARY KEY (id);


--
-- Name: evidence_files evidence_files_storage_key_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.evidence_files
    ADD CONSTRAINT evidence_files_storage_key_key UNIQUE (storage_key);


--
-- Name: insurance_change_requests insurance_change_requests_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_change_requests
    ADD CONSTRAINT insurance_change_requests_pkey PRIMARY KEY (id);


--
-- Name: insurance_profiles insurance_profiles_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_profiles
    ADD CONSTRAINT insurance_profiles_pkey PRIMARY KEY (owner_uid, id);


--
-- Name: insurance_user_links insurance_user_links_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_user_links
    ADD CONSTRAINT insurance_user_links_pkey PRIMARY KEY (normalized_number);


--
-- Name: notifications notifications_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (recipient_uid, id);


--
-- Name: notifications notifications_recipient_uid_event_id_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.notifications
    ADD CONSTRAINT notifications_recipient_uid_event_id_key UNIQUE (recipient_uid, event_id);


--
-- Name: official_form_parties official_form_parties_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.official_form_parties
    ADD CONSTRAINT official_form_parties_pkey PRIMARY KEY (owner_uid, constat_id, side);


--
-- Name: official_forms official_forms_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.official_forms
    ADD CONSTRAINT official_forms_pkey PRIMARY KEY (owner_uid, constat_id);


--
-- Name: outbox_events outbox_events_deduplication_key_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.outbox_events
    ADD CONSTRAINT outbox_events_deduplication_key_key UNIQUE (deduplication_key);


--
-- Name: outbox_events outbox_events_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.outbox_events
    ADD CONSTRAINT outbox_events_pkey PRIMARY KEY (id);


--
-- Name: scan_profile_links scan_profile_links_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.scan_profile_links
    ADD CONSTRAINT scan_profile_links_pkey PRIMARY KEY (owner_uid, scan_id);


--
-- Name: schema_migrations schema_migrations_filename_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.schema_migrations
    ADD CONSTRAINT schema_migrations_filename_key UNIQUE (filename);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: user_primary_profiles user_primary_profiles_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.user_primary_profiles
    ADD CONSTRAINT user_primary_profiles_pkey PRIMARY KEY (owner_uid);


--
-- Name: users users_email_normalized_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.users
    ADD CONSTRAINT users_email_normalized_key UNIQUE (email_normalized);


--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (uid);


--
-- Name: vehicle_profiles vehicle_profiles_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.vehicle_profiles
    ADD CONSTRAINT vehicle_profiles_pkey PRIMARY KEY (owner_uid, id);


--
-- Name: workflow_events workflow_events_owner_uid_constat_id_aggregate_version_key; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.workflow_events
    ADD CONSTRAINT workflow_events_owner_uid_constat_id_aggregate_version_key UNIQUE (owner_uid, constat_id, aggregate_version);


--
-- Name: workflow_events workflow_events_pkey; Type: CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.workflow_events
    ADD CONSTRAINT workflow_events_pkey PRIMARY KEY (id);


--
-- Name: admin_mfa_factors_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX admin_mfa_factors_fk_1_idx ON axiora.admin_mfa_factors USING btree (user_uid);


--
-- Name: analysis_pending_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX analysis_pending_idx ON axiora.ai_analyses USING btree (status, created_at) WHERE (status = ANY (ARRAY['pending'::text, 'processing'::text]));


--
-- Name: analysis_scan_date_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX analysis_scan_date_idx ON axiora.ai_analyses USING btree (owner_uid, scan_id, created_at DESC);


--
-- Name: api_idempotency_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX api_idempotency_fk_1_idx ON axiora.api_idempotency USING btree (owner_uid, constat_id);


--
-- Name: auth_action_tokens_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX auth_action_tokens_fk_1_idx ON axiora.auth_action_tokens USING btree (user_uid);


--
-- Name: auth_sessions_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX auth_sessions_fk_1_idx ON axiora.auth_sessions USING btree (user_uid, replaced_by);


--
-- Name: constat_admin_decisions_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_admin_decisions_fk_2_idx ON axiora.constat_admin_decisions USING btree (owner_uid, constat_id, revision);


--
-- Name: constat_admin_decisions_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_admin_decisions_fk_3_idx ON axiora.constat_admin_decisions USING btree (reviewed_by);


--
-- Name: constat_admin_decisions_fk_4_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_admin_decisions_fk_4_idx ON axiora.constat_admin_decisions USING btree (idempotency_record_id);


--
-- Name: constat_corrections_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_corrections_fk_2_idx ON axiora.constat_corrections USING btree (owner_uid, constat_id, base_revision);


--
-- Name: constat_corrections_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_corrections_fk_3_idx ON axiora.constat_corrections USING btree (owner_uid, constat_id, resolved_revision);


--
-- Name: constat_corrections_fk_4_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_corrections_fk_4_idx ON axiora.constat_corrections USING btree (requested_by);


--
-- Name: constat_corrections_fk_5_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_corrections_fk_5_idx ON axiora.constat_corrections USING btree (resolved_by);


--
-- Name: constat_parties_fk_10_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_parties_fk_10_idx ON axiora.constat_parties USING btree (rejected_by);


--
-- Name: constat_parties_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_parties_fk_2_idx ON axiora.constat_parties USING btree (profile_owner_uid, driver_profile_id);


--
-- Name: constat_parties_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_parties_fk_3_idx ON axiora.constat_parties USING btree (profile_owner_uid, vehicle_profile_id);


--
-- Name: constat_parties_fk_4_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_parties_fk_4_idx ON axiora.constat_parties USING btree (profile_owner_uid, insurance_profile_id);


--
-- Name: constat_parties_fk_5_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_parties_fk_5_idx ON axiora.constat_parties USING btree (owner_uid, constat_id, confirmed_revision);


--
-- Name: constat_parties_fk_8_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_parties_fk_8_idx ON axiora.constat_parties USING btree (completed_by);


--
-- Name: constat_parties_fk_9_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_parties_fk_9_idx ON axiora.constat_parties USING btree (confirmed_by);


--
-- Name: constat_party_circumstances_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_party_circumstances_fk_2_idx ON axiora.constat_party_circumstances USING btree (circumstance_code);


--
-- Name: constat_revisions_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_revisions_fk_2_idx ON axiora.constat_revisions USING btree (created_by);


--
-- Name: constat_scan_links_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_scan_links_fk_2_idx ON axiora.constat_scan_links USING btree (owner_uid, scan_id);


--
-- Name: constat_scan_links_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constat_scan_links_fk_3_idx ON axiora.constat_scan_links USING btree (owner_uid, constat_id, linked_revision);


--
-- Name: constats_current_revision_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constats_current_revision_idx ON axiora.constats USING btree (owner_uid, id, current_revision);


--
-- Name: constats_owner_date_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constats_owner_date_idx ON axiora.constats USING btree (owner_uid, created_at DESC, id);


--
-- Name: constats_queue_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX constats_queue_idx ON axiora.constats USING btree (status, approval_status, submitted_at, owner_uid, id);


--
-- Name: constats_request_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE UNIQUE INDEX constats_request_idx ON axiora.constats USING btree (owner_uid, client_request_id) WHERE (client_request_id IS NOT NULL);


--
-- Name: correction_open_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE UNIQUE INDEX correction_open_idx ON axiora.constat_corrections USING btree (owner_uid, constat_id) WHERE (resolved_at IS NULL);


--
-- Name: document_scans_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX document_scans_fk_1_idx ON axiora.document_scans USING btree (owner_uid, file_id);


--
-- Name: driver_profiles_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX driver_profiles_fk_1_idx ON axiora.driver_profiles USING btree (owner_uid, document_scan_id);


--
-- Name: events_constat_date_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX events_constat_date_idx ON axiora.workflow_events USING btree (owner_uid, constat_id, created_at, id);


--
-- Name: events_insurance_date_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX events_insurance_date_idx ON axiora.workflow_events USING btree (insurance_request_id, created_at);


--
-- Name: evidence_reconcile_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX evidence_reconcile_idx ON axiora.evidence_files USING btree (state, created_at);


--
-- Name: insurance_active_owner_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE UNIQUE INDEX insurance_active_owner_idx ON axiora.insurance_user_links USING btree (owner_uid) WHERE (status = 'active'::text);


--
-- Name: insurance_change_requests_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX insurance_change_requests_fk_2_idx ON axiora.insurance_change_requests USING btree (old_normalized_number);


--
-- Name: insurance_change_requests_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX insurance_change_requests_fk_3_idx ON axiora.insurance_change_requests USING btree (reviewed_by);


--
-- Name: insurance_changed_request_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX insurance_changed_request_idx ON axiora.insurance_user_links USING btree (changed_by_request_id);


--
-- Name: insurance_profiles_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX insurance_profiles_fk_1_idx ON axiora.insurance_profiles USING btree (owner_uid, document_scan_id);


--
-- Name: insurance_review_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX insurance_review_idx ON axiora.insurance_change_requests USING btree (status, created_at, id);


--
-- Name: insurance_user_date_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX insurance_user_date_idx ON axiora.insurance_change_requests USING btree (user_uid, created_at DESC);


--
-- Name: insurance_user_links_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX insurance_user_links_fk_1_idx ON axiora.insurance_user_links USING btree (owner_uid);


--
-- Name: insurance_user_links_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX insurance_user_links_fk_2_idx ON axiora.insurance_user_links USING btree (replaced_by);


--
-- Name: notifications_date_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX notifications_date_idx ON axiora.notifications USING btree (recipient_uid, created_at DESC, id);


--
-- Name: notifications_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX notifications_fk_1_idx ON axiora.notifications USING btree (owner_uid, constat_id);


--
-- Name: notifications_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX notifications_fk_3_idx ON axiora.notifications USING btree (insurance_request_id);


--
-- Name: notifications_fk_4_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX notifications_fk_4_idx ON axiora.notifications USING btree (event_id);


--
-- Name: notifications_unread_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX notifications_unread_idx ON axiora.notifications USING btree (recipient_uid, created_at DESC) WHERE (read_at IS NULL);


--
-- Name: outbox_available_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX outbox_available_idx ON axiora.outbox_events USING btree (available_at, id) WHERE (status = ANY (ARRAY['pending'::text, 'failed'::text]));


--
-- Name: outbox_lease_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX outbox_lease_idx ON axiora.outbox_events USING btree (lease_until) WHERE (status = 'processing'::text);


--
-- Name: parties_inbox_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX parties_inbox_idx ON axiora.constat_parties USING btree (user_uid, side, owner_uid, constat_id);


--
-- Name: scan_profile_links_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX scan_profile_links_fk_2_idx ON axiora.scan_profile_links USING btree (owner_uid, driver_profile_id);


--
-- Name: scan_profile_links_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX scan_profile_links_fk_3_idx ON axiora.scan_profile_links USING btree (owner_uid, vehicle_profile_id);


--
-- Name: scan_profile_links_fk_4_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX scan_profile_links_fk_4_idx ON axiora.scan_profile_links USING btree (owner_uid, insurance_profile_id);


--
-- Name: scans_date_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX scans_date_idx ON axiora.document_scans USING btree (owner_uid, created_at DESC, id);


--
-- Name: sessions_family_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX sessions_family_idx ON axiora.auth_sessions USING btree (family_id);


--
-- Name: sessions_user_expiry_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX sessions_user_expiry_idx ON axiora.auth_sessions USING btree (user_uid, expires_at);


--
-- Name: tokens_expiry_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX tokens_expiry_idx ON axiora.auth_action_tokens USING btree (expires_at);


--
-- Name: user_primary_profiles_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX user_primary_profiles_fk_1_idx ON axiora.user_primary_profiles USING btree (owner_uid, driver_profile_id);


--
-- Name: user_primary_profiles_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX user_primary_profiles_fk_2_idx ON axiora.user_primary_profiles USING btree (owner_uid, vehicle_profile_id);


--
-- Name: user_primary_profiles_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX user_primary_profiles_fk_3_idx ON axiora.user_primary_profiles USING btree (owner_uid, insurance_profile_id);


--
-- Name: vehicle_profiles_fk_1_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX vehicle_profiles_fk_1_idx ON axiora.vehicle_profiles USING btree (owner_uid, document_scan_id);


--
-- Name: vehicle_profiles_fk_2_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX vehicle_profiles_fk_2_idx ON axiora.vehicle_profiles USING btree (owner_uid, insurance_profile_id);


--
-- Name: workflow_events_fk_3_idx; Type: INDEX; Schema: axiora; Owner: axiora_owner
--

CREATE INDEX workflow_events_fk_3_idx ON axiora.workflow_events USING btree (actor_uid);


--
-- Name: constat_admin_decisions admin_decision_reviewer; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER admin_decision_reviewer BEFORE INSERT ON axiora.constat_admin_decisions FOR EACH ROW EXECUTE FUNCTION axiora.guard_admin_decision();


--
-- Name: api_idempotency api_idempotency_immutable; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER api_idempotency_immutable BEFORE DELETE OR UPDATE ON axiora.api_idempotency FOR EACH ROW EXECUTE FUNCTION axiora.immutable_row();


--
-- Name: constat_admin_decisions constat_admin_decisions_immutable; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_admin_decisions_immutable BEFORE DELETE OR UPDATE ON axiora.constat_admin_decisions FOR EACH ROW EXECUTE FUNCTION axiora.immutable_row();


--
-- Name: constat_admin_decisions constat_admin_decisions_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_admin_decisions_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.constat_admin_decisions FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: constats constat_aggregate_check; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE CONSTRAINT TRIGGER constat_aggregate_check AFTER INSERT OR UPDATE ON axiora.constats DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION axiora.check_constat_aggregate();


--
-- Name: constat_corrections constat_corrections_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_corrections_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.constat_corrections FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: constat_parties constat_parties_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_parties_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.constat_parties FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: constat_parties constat_parties_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_parties_touch BEFORE UPDATE ON axiora.constat_parties FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: constat_party_circumstances constat_party_circumstances_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_party_circumstances_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.constat_party_circumstances FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: constat_revisions constat_revisions_immutable; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_revisions_immutable BEFORE DELETE OR UPDATE ON axiora.constat_revisions FOR EACH ROW EXECUTE FUNCTION axiora.immutable_row();


--
-- Name: constat_revisions constat_revisions_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_revisions_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.constat_revisions FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: constat_scan_links constat_scan_links_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_scan_links_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.constat_scan_links FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: constat_witnesses constat_witnesses_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constat_witnesses_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.constat_witnesses FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: constats constats_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constats_touch BEFORE UPDATE ON axiora.constats FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: constats constats_transition; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER constats_transition BEFORE UPDATE ON axiora.constats FOR EACH ROW EXECUTE FUNCTION axiora.guard_constat_transition();


--
-- Name: constat_corrections correction_aggregate_check; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE CONSTRAINT TRIGGER correction_aggregate_check AFTER INSERT OR DELETE OR UPDATE ON axiora.constat_corrections DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION axiora.check_constat_aggregate();


--
-- Name: constat_corrections correction_resolution; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER correction_resolution BEFORE UPDATE ON axiora.constat_corrections FOR EACH ROW EXECUTE FUNCTION axiora.guard_correction_resolution();


--
-- Name: constat_admin_decisions decision_aggregate_check; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE CONSTRAINT TRIGGER decision_aggregate_check AFTER INSERT ON axiora.constat_admin_decisions DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION axiora.check_constat_aggregate();


--
-- Name: document_scans document_scans_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER document_scans_touch BEFORE UPDATE ON axiora.document_scans FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: driver_profiles driver_profiles_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER driver_profiles_touch BEFORE UPDATE ON axiora.driver_profiles FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: constat_scan_links evidence_aggregate_check; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE CONSTRAINT TRIGGER evidence_aggregate_check AFTER INSERT OR DELETE OR UPDATE ON axiora.constat_scan_links DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION axiora.check_constat_aggregate();


--
-- Name: evidence_files evidence_immutable; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER evidence_immutable BEFORE UPDATE ON axiora.evidence_files FOR EACH ROW EXECUTE FUNCTION axiora.guard_evidence();


--
-- Name: insurance_change_requests insurance_change_requests_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER insurance_change_requests_touch BEFORE UPDATE ON axiora.insurance_change_requests FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: insurance_profiles insurance_profiles_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER insurance_profiles_touch BEFORE UPDATE ON axiora.insurance_profiles FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: insurance_change_requests insurance_review; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER insurance_review BEFORE UPDATE ON axiora.insurance_change_requests FOR EACH ROW EXECUTE FUNCTION axiora.guard_insurance_review();


--
-- Name: insurance_user_links insurance_user_links_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER insurance_user_links_touch BEFORE UPDATE ON axiora.insurance_user_links FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: official_form_parties official_form_parties_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER official_form_parties_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.official_form_parties FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: official_form_parties official_form_parties_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER official_form_parties_touch BEFORE UPDATE ON axiora.official_form_parties FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: official_forms official_forms_lock; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER official_forms_lock BEFORE INSERT OR DELETE OR UPDATE ON axiora.official_forms FOR EACH ROW EXECUTE FUNCTION axiora.lock_constat_parent();


--
-- Name: official_forms official_forms_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER official_forms_touch BEFORE UPDATE ON axiora.official_forms FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: constat_parties party_aggregate_check; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE CONSTRAINT TRIGGER party_aggregate_check AFTER INSERT OR DELETE OR UPDATE ON axiora.constat_parties DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION axiora.check_constat_aggregate();


--
-- Name: document_scans scan_file_identity; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER scan_file_identity BEFORE UPDATE ON axiora.document_scans FOR EACH ROW EXECUTE FUNCTION axiora.guard_scan_file();


--
-- Name: user_primary_profiles user_primary_profiles_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER user_primary_profiles_touch BEFORE UPDATE ON axiora.user_primary_profiles FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: users users_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER users_touch BEFORE UPDATE ON axiora.users FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: vehicle_profiles vehicle_profiles_touch; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER vehicle_profiles_touch BEFORE UPDATE ON axiora.vehicle_profiles FOR EACH ROW EXECUTE FUNCTION axiora.touch_updated_at();


--
-- Name: workflow_events workflow_events_immutable; Type: TRIGGER; Schema: axiora; Owner: axiora_owner
--

CREATE TRIGGER workflow_events_immutable BEFORE DELETE OR UPDATE ON axiora.workflow_events FOR EACH ROW EXECUTE FUNCTION axiora.immutable_row();


--
-- Name: admin_mfa_factors admin_mfa_factors_user_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.admin_mfa_factors
    ADD CONSTRAINT admin_mfa_factors_user_uid_fkey FOREIGN KEY (user_uid) REFERENCES axiora.users(uid);


--
-- Name: admin_mfa_recovery_codes admin_mfa_recovery_codes_factor_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.admin_mfa_recovery_codes
    ADD CONSTRAINT admin_mfa_recovery_codes_factor_id_fkey FOREIGN KEY (factor_id) REFERENCES axiora.admin_mfa_factors(id);


--
-- Name: ai_analyses ai_analyses_owner_uid_scan_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.ai_analyses
    ADD CONSTRAINT ai_analyses_owner_uid_scan_id_fkey FOREIGN KEY (owner_uid, scan_id) REFERENCES axiora.document_scans(owner_uid, id);


--
-- Name: api_idempotency api_idempotency_actor_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.api_idempotency
    ADD CONSTRAINT api_idempotency_actor_uid_fkey FOREIGN KEY (actor_uid) REFERENCES axiora.users(uid);


--
-- Name: api_idempotency api_idempotency_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.api_idempotency
    ADD CONSTRAINT api_idempotency_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id) MATCH FULL;


--
-- Name: auth_action_tokens auth_action_tokens_user_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_action_tokens
    ADD CONSTRAINT auth_action_tokens_user_uid_fkey FOREIGN KEY (user_uid) REFERENCES axiora.users(uid);


--
-- Name: auth_credentials auth_credentials_user_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_credentials
    ADD CONSTRAINT auth_credentials_user_uid_fkey FOREIGN KEY (user_uid) REFERENCES axiora.users(uid);


--
-- Name: auth_sessions auth_sessions_user_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_sessions
    ADD CONSTRAINT auth_sessions_user_uid_fkey FOREIGN KEY (user_uid) REFERENCES axiora.users(uid);


--
-- Name: auth_sessions auth_sessions_user_uid_replaced_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.auth_sessions
    ADD CONSTRAINT auth_sessions_user_uid_replaced_by_fkey FOREIGN KEY (user_uid, replaced_by) REFERENCES axiora.auth_sessions(user_uid, id);


--
-- Name: constat_admin_decisions constat_admin_decisions_idempotency_record_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_admin_decisions
    ADD CONSTRAINT constat_admin_decisions_idempotency_record_id_fkey FOREIGN KEY (idempotency_record_id) REFERENCES axiora.api_idempotency(id);


--
-- Name: constat_admin_decisions constat_admin_decisions_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_admin_decisions
    ADD CONSTRAINT constat_admin_decisions_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id);


--
-- Name: constat_admin_decisions constat_admin_decisions_owner_uid_constat_id_revision_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_admin_decisions
    ADD CONSTRAINT constat_admin_decisions_owner_uid_constat_id_revision_fkey FOREIGN KEY (owner_uid, constat_id, revision) REFERENCES axiora.constat_revisions(owner_uid, constat_id, revision);


--
-- Name: constat_admin_decisions constat_admin_decisions_reviewed_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_admin_decisions
    ADD CONSTRAINT constat_admin_decisions_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES axiora.users(uid);


--
-- Name: constat_corrections constat_corrections_owner_uid_constat_id_base_revision_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_corrections
    ADD CONSTRAINT constat_corrections_owner_uid_constat_id_base_revision_fkey FOREIGN KEY (owner_uid, constat_id, base_revision) REFERENCES axiora.constat_revisions(owner_uid, constat_id, revision);


--
-- Name: constat_corrections constat_corrections_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_corrections
    ADD CONSTRAINT constat_corrections_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id);


--
-- Name: constat_corrections constat_corrections_owner_uid_constat_id_resolved_revision_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_corrections
    ADD CONSTRAINT constat_corrections_owner_uid_constat_id_resolved_revision_fkey FOREIGN KEY (owner_uid, constat_id, resolved_revision) REFERENCES axiora.constat_revisions(owner_uid, constat_id, revision);


--
-- Name: constat_corrections constat_corrections_requested_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_corrections
    ADD CONSTRAINT constat_corrections_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES axiora.users(uid);


--
-- Name: constat_corrections constat_corrections_resolved_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_corrections
    ADD CONSTRAINT constat_corrections_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES axiora.users(uid);


--
-- Name: constats constat_current_revision_fk; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constats
    ADD CONSTRAINT constat_current_revision_fk FOREIGN KEY (owner_uid, id, current_revision) REFERENCES axiora.constat_revisions(owner_uid, constat_id, revision) DEFERRABLE INITIALLY DEFERRED;


--
-- Name: constat_parties constat_parties_completed_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_completed_by_fkey FOREIGN KEY (completed_by) REFERENCES axiora.users(uid);


--
-- Name: constat_parties constat_parties_confirmed_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_confirmed_by_fkey FOREIGN KEY (confirmed_by) REFERENCES axiora.users(uid);


--
-- Name: constat_parties constat_parties_owner_uid_constat_id_confirmed_revision_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_owner_uid_constat_id_confirmed_revision_fkey FOREIGN KEY (owner_uid, constat_id, confirmed_revision) REFERENCES axiora.constat_revisions(owner_uid, constat_id, revision);


--
-- Name: constat_parties constat_parties_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id);


--
-- Name: constat_parties constat_parties_profile_owner_uid_driver_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_profile_owner_uid_driver_profile_id_fkey FOREIGN KEY (profile_owner_uid, driver_profile_id) REFERENCES axiora.driver_profiles(owner_uid, id);


--
-- Name: constat_parties constat_parties_profile_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_profile_owner_uid_fkey FOREIGN KEY (profile_owner_uid) REFERENCES axiora.users(uid);


--
-- Name: constat_parties constat_parties_profile_owner_uid_insurance_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_profile_owner_uid_insurance_profile_id_fkey FOREIGN KEY (profile_owner_uid, insurance_profile_id) REFERENCES axiora.insurance_profiles(owner_uid, id);


--
-- Name: constat_parties constat_parties_profile_owner_uid_vehicle_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_profile_owner_uid_vehicle_profile_id_fkey FOREIGN KEY (profile_owner_uid, vehicle_profile_id) REFERENCES axiora.vehicle_profiles(owner_uid, id);


--
-- Name: constat_parties constat_parties_rejected_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_rejected_by_fkey FOREIGN KEY (rejected_by) REFERENCES axiora.users(uid);


--
-- Name: constat_parties constat_parties_user_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_parties
    ADD CONSTRAINT constat_parties_user_uid_fkey FOREIGN KEY (user_uid) REFERENCES axiora.users(uid);


--
-- Name: constat_party_circumstances constat_party_circumstances_circumstance_code_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_party_circumstances
    ADD CONSTRAINT constat_party_circumstances_circumstance_code_fkey FOREIGN KEY (circumstance_code) REFERENCES axiora.circumstances(code);


--
-- Name: constat_party_circumstances constat_party_circumstances_owner_uid_constat_id_side_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_party_circumstances
    ADD CONSTRAINT constat_party_circumstances_owner_uid_constat_id_side_fkey FOREIGN KEY (owner_uid, constat_id, side) REFERENCES axiora.official_form_parties(owner_uid, constat_id, side);


--
-- Name: constat_revisions constat_revisions_created_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_revisions
    ADD CONSTRAINT constat_revisions_created_by_fkey FOREIGN KEY (created_by) REFERENCES axiora.users(uid);


--
-- Name: constat_revisions constat_revisions_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_revisions
    ADD CONSTRAINT constat_revisions_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id);


--
-- Name: constat_scan_links constat_scan_links_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_scan_links
    ADD CONSTRAINT constat_scan_links_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id);


--
-- Name: constat_scan_links constat_scan_links_owner_uid_constat_id_linked_revision_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_scan_links
    ADD CONSTRAINT constat_scan_links_owner_uid_constat_id_linked_revision_fkey FOREIGN KEY (owner_uid, constat_id, linked_revision) REFERENCES axiora.constat_revisions(owner_uid, constat_id, revision);


--
-- Name: constat_scan_links constat_scan_links_owner_uid_scan_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_scan_links
    ADD CONSTRAINT constat_scan_links_owner_uid_scan_id_fkey FOREIGN KEY (owner_uid, scan_id) REFERENCES axiora.document_scans(owner_uid, id);


--
-- Name: constat_witnesses constat_witnesses_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constat_witnesses
    ADD CONSTRAINT constat_witnesses_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.official_forms(owner_uid, constat_id);


--
-- Name: constats constats_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.constats
    ADD CONSTRAINT constats_owner_uid_fkey FOREIGN KEY (owner_uid) REFERENCES axiora.users(uid);


--
-- Name: document_scans document_scans_owner_uid_file_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.document_scans
    ADD CONSTRAINT document_scans_owner_uid_file_id_fkey FOREIGN KEY (owner_uid, file_id) REFERENCES axiora.evidence_files(owner_uid, id);


--
-- Name: document_scans document_scans_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.document_scans
    ADD CONSTRAINT document_scans_owner_uid_fkey FOREIGN KEY (owner_uid) REFERENCES axiora.users(uid);


--
-- Name: driver_profiles driver_profiles_owner_uid_document_scan_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.driver_profiles
    ADD CONSTRAINT driver_profiles_owner_uid_document_scan_id_fkey FOREIGN KEY (owner_uid, document_scan_id) REFERENCES axiora.document_scans(owner_uid, id);


--
-- Name: driver_profiles driver_profiles_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.driver_profiles
    ADD CONSTRAINT driver_profiles_owner_uid_fkey FOREIGN KEY (owner_uid) REFERENCES axiora.users(uid);


--
-- Name: evidence_files evidence_files_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.evidence_files
    ADD CONSTRAINT evidence_files_owner_uid_fkey FOREIGN KEY (owner_uid) REFERENCES axiora.users(uid);


--
-- Name: insurance_change_requests insurance_change_requests_old_normalized_number_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_change_requests
    ADD CONSTRAINT insurance_change_requests_old_normalized_number_fkey FOREIGN KEY (old_normalized_number) REFERENCES axiora.insurance_user_links(normalized_number);


--
-- Name: insurance_change_requests insurance_change_requests_reviewed_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_change_requests
    ADD CONSTRAINT insurance_change_requests_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES axiora.users(uid);


--
-- Name: insurance_change_requests insurance_change_requests_user_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_change_requests
    ADD CONSTRAINT insurance_change_requests_user_uid_fkey FOREIGN KEY (user_uid) REFERENCES axiora.users(uid);


--
-- Name: insurance_user_links insurance_link_change_fk; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_user_links
    ADD CONSTRAINT insurance_link_change_fk FOREIGN KEY (changed_by_request_id) REFERENCES axiora.insurance_change_requests(id) DEFERRABLE INITIALLY DEFERRED;


--
-- Name: insurance_profiles insurance_profiles_owner_uid_document_scan_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_profiles
    ADD CONSTRAINT insurance_profiles_owner_uid_document_scan_id_fkey FOREIGN KEY (owner_uid, document_scan_id) REFERENCES axiora.document_scans(owner_uid, id);


--
-- Name: insurance_profiles insurance_profiles_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_profiles
    ADD CONSTRAINT insurance_profiles_owner_uid_fkey FOREIGN KEY (owner_uid) REFERENCES axiora.users(uid);


--
-- Name: insurance_user_links insurance_user_links_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_user_links
    ADD CONSTRAINT insurance_user_links_owner_uid_fkey FOREIGN KEY (owner_uid) REFERENCES axiora.users(uid);


--
-- Name: insurance_user_links insurance_user_links_replaced_by_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.insurance_user_links
    ADD CONSTRAINT insurance_user_links_replaced_by_fkey FOREIGN KEY (replaced_by) REFERENCES axiora.insurance_user_links(normalized_number);


--
-- Name: notifications notifications_event_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.notifications
    ADD CONSTRAINT notifications_event_id_fkey FOREIGN KEY (event_id) REFERENCES axiora.workflow_events(id);


--
-- Name: notifications notifications_insurance_request_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.notifications
    ADD CONSTRAINT notifications_insurance_request_id_fkey FOREIGN KEY (insurance_request_id) REFERENCES axiora.insurance_change_requests(id);


--
-- Name: notifications notifications_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.notifications
    ADD CONSTRAINT notifications_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id) MATCH FULL;


--
-- Name: notifications notifications_recipient_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.notifications
    ADD CONSTRAINT notifications_recipient_uid_fkey FOREIGN KEY (recipient_uid) REFERENCES axiora.users(uid);


--
-- Name: official_form_parties official_form_parties_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.official_form_parties
    ADD CONSTRAINT official_form_parties_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.official_forms(owner_uid, constat_id);


--
-- Name: official_form_parties official_form_parties_owner_uid_constat_id_side_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.official_form_parties
    ADD CONSTRAINT official_form_parties_owner_uid_constat_id_side_fkey FOREIGN KEY (owner_uid, constat_id, side) REFERENCES axiora.constat_parties(owner_uid, constat_id, side);


--
-- Name: official_forms official_forms_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.official_forms
    ADD CONSTRAINT official_forms_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id);


--
-- Name: scan_profile_links scan_profile_links_owner_uid_driver_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.scan_profile_links
    ADD CONSTRAINT scan_profile_links_owner_uid_driver_profile_id_fkey FOREIGN KEY (owner_uid, driver_profile_id) REFERENCES axiora.driver_profiles(owner_uid, id);


--
-- Name: scan_profile_links scan_profile_links_owner_uid_insurance_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.scan_profile_links
    ADD CONSTRAINT scan_profile_links_owner_uid_insurance_profile_id_fkey FOREIGN KEY (owner_uid, insurance_profile_id) REFERENCES axiora.insurance_profiles(owner_uid, id);


--
-- Name: scan_profile_links scan_profile_links_owner_uid_scan_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.scan_profile_links
    ADD CONSTRAINT scan_profile_links_owner_uid_scan_id_fkey FOREIGN KEY (owner_uid, scan_id) REFERENCES axiora.document_scans(owner_uid, id);


--
-- Name: scan_profile_links scan_profile_links_owner_uid_vehicle_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.scan_profile_links
    ADD CONSTRAINT scan_profile_links_owner_uid_vehicle_profile_id_fkey FOREIGN KEY (owner_uid, vehicle_profile_id) REFERENCES axiora.vehicle_profiles(owner_uid, id);


--
-- Name: user_primary_profiles user_primary_profiles_owner_uid_driver_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.user_primary_profiles
    ADD CONSTRAINT user_primary_profiles_owner_uid_driver_profile_id_fkey FOREIGN KEY (owner_uid, driver_profile_id) REFERENCES axiora.driver_profiles(owner_uid, id);


--
-- Name: user_primary_profiles user_primary_profiles_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.user_primary_profiles
    ADD CONSTRAINT user_primary_profiles_owner_uid_fkey FOREIGN KEY (owner_uid) REFERENCES axiora.users(uid);


--
-- Name: user_primary_profiles user_primary_profiles_owner_uid_insurance_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.user_primary_profiles
    ADD CONSTRAINT user_primary_profiles_owner_uid_insurance_profile_id_fkey FOREIGN KEY (owner_uid, insurance_profile_id) REFERENCES axiora.insurance_profiles(owner_uid, id);


--
-- Name: user_primary_profiles user_primary_profiles_owner_uid_vehicle_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.user_primary_profiles
    ADD CONSTRAINT user_primary_profiles_owner_uid_vehicle_profile_id_fkey FOREIGN KEY (owner_uid, vehicle_profile_id) REFERENCES axiora.vehicle_profiles(owner_uid, id);


--
-- Name: vehicle_profiles vehicle_profiles_owner_uid_document_scan_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.vehicle_profiles
    ADD CONSTRAINT vehicle_profiles_owner_uid_document_scan_id_fkey FOREIGN KEY (owner_uid, document_scan_id) REFERENCES axiora.document_scans(owner_uid, id);


--
-- Name: vehicle_profiles vehicle_profiles_owner_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.vehicle_profiles
    ADD CONSTRAINT vehicle_profiles_owner_uid_fkey FOREIGN KEY (owner_uid) REFERENCES axiora.users(uid);


--
-- Name: vehicle_profiles vehicle_profiles_owner_uid_insurance_profile_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.vehicle_profiles
    ADD CONSTRAINT vehicle_profiles_owner_uid_insurance_profile_id_fkey FOREIGN KEY (owner_uid, insurance_profile_id) REFERENCES axiora.insurance_profiles(owner_uid, id);


--
-- Name: workflow_events workflow_events_actor_uid_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.workflow_events
    ADD CONSTRAINT workflow_events_actor_uid_fkey FOREIGN KEY (actor_uid) REFERENCES axiora.users(uid);


--
-- Name: workflow_events workflow_events_insurance_request_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.workflow_events
    ADD CONSTRAINT workflow_events_insurance_request_id_fkey FOREIGN KEY (insurance_request_id) REFERENCES axiora.insurance_change_requests(id);


--
-- Name: workflow_events workflow_events_owner_uid_constat_id_fkey; Type: FK CONSTRAINT; Schema: axiora; Owner: axiora_owner
--

ALTER TABLE ONLY axiora.workflow_events
    ADD CONSTRAINT workflow_events_owner_uid_constat_id_fkey FOREIGN KEY (owner_uid, constat_id) REFERENCES axiora.constats(owner_uid, id) MATCH FULL;


--
-- Name: SCHEMA axiora; Type: ACL; Schema: -; Owner: axiora_owner
--

GRANT USAGE ON SCHEMA axiora TO axiora_app;
GRANT USAGE ON SCHEMA axiora TO axiora_auth;


--
-- Name: FUNCTION check_constat_aggregate(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.check_constat_aggregate() FROM PUBLIC;


--
-- Name: FUNCTION guard_admin_decision(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.guard_admin_decision() FROM PUBLIC;


--
-- Name: FUNCTION guard_constat_transition(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.guard_constat_transition() FROM PUBLIC;


--
-- Name: FUNCTION guard_correction_resolution(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.guard_correction_resolution() FROM PUBLIC;


--
-- Name: FUNCTION guard_evidence(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.guard_evidence() FROM PUBLIC;


--
-- Name: FUNCTION guard_insurance_review(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.guard_insurance_review() FROM PUBLIC;


--
-- Name: FUNCTION guard_scan_file(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.guard_scan_file() FROM PUBLIC;


--
-- Name: FUNCTION immutable_row(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.immutable_row() FROM PUBLIC;


--
-- Name: FUNCTION lock_constat_parent(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.lock_constat_parent() FROM PUBLIC;


--
-- Name: FUNCTION touch_updated_at(); Type: ACL; Schema: axiora; Owner: axiora_owner
--

REVOKE ALL ON FUNCTION axiora.touch_updated_at() FROM PUBLIC;


--
-- Name: TABLE constat_admin_decisions; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT ON TABLE axiora.constat_admin_decisions TO axiora_app;


--
-- Name: TABLE constat_parties; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.constat_parties TO axiora_app;


--
-- Name: TABLE constats; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.constats TO axiora_app;


--
-- Name: TABLE admin_constat_queue; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT ON TABLE axiora.admin_constat_queue TO axiora_app;


--
-- Name: COLUMN admin_mfa_factors.id; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(id),INSERT(id) ON TABLE axiora.admin_mfa_factors TO axiora_auth;


--
-- Name: COLUMN admin_mfa_factors.user_uid; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(user_uid),INSERT(user_uid) ON TABLE axiora.admin_mfa_factors TO axiora_auth;


--
-- Name: COLUMN admin_mfa_factors.secret_ciphertext; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(secret_ciphertext),INSERT(secret_ciphertext),UPDATE(secret_ciphertext) ON TABLE axiora.admin_mfa_factors TO axiora_auth;


--
-- Name: COLUMN admin_mfa_factors.key_version; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(key_version),INSERT(key_version),UPDATE(key_version) ON TABLE axiora.admin_mfa_factors TO axiora_auth;


--
-- Name: COLUMN admin_mfa_factors.confirmed_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(confirmed_at),INSERT(confirmed_at),UPDATE(confirmed_at) ON TABLE axiora.admin_mfa_factors TO axiora_auth;


--
-- Name: COLUMN admin_mfa_factors.revoked_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(revoked_at),INSERT(revoked_at),UPDATE(revoked_at) ON TABLE axiora.admin_mfa_factors TO axiora_auth;


--
-- Name: COLUMN admin_mfa_factors.last_accepted_step; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(last_accepted_step),INSERT(last_accepted_step),UPDATE(last_accepted_step) ON TABLE axiora.admin_mfa_factors TO axiora_auth;


--
-- Name: COLUMN admin_mfa_factors.created_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(created_at),INSERT(created_at) ON TABLE axiora.admin_mfa_factors TO axiora_auth;


--
-- Name: COLUMN admin_mfa_recovery_codes.factor_id; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(factor_id),INSERT(factor_id) ON TABLE axiora.admin_mfa_recovery_codes TO axiora_auth;


--
-- Name: COLUMN admin_mfa_recovery_codes.id; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(id),INSERT(id) ON TABLE axiora.admin_mfa_recovery_codes TO axiora_auth;


--
-- Name: COLUMN admin_mfa_recovery_codes.code_hash; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(code_hash),INSERT(code_hash) ON TABLE axiora.admin_mfa_recovery_codes TO axiora_auth;


--
-- Name: COLUMN admin_mfa_recovery_codes.used_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(used_at),INSERT(used_at),UPDATE(used_at) ON TABLE axiora.admin_mfa_recovery_codes TO axiora_auth;


--
-- Name: COLUMN admin_mfa_recovery_codes.created_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(created_at),INSERT(created_at) ON TABLE axiora.admin_mfa_recovery_codes TO axiora_auth;


--
-- Name: TABLE ai_analyses; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.ai_analyses TO axiora_app;


--
-- Name: TABLE api_idempotency; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT ON TABLE axiora.api_idempotency TO axiora_app;


--
-- Name: COLUMN auth_action_tokens.id; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(id),INSERT(id) ON TABLE axiora.auth_action_tokens TO axiora_auth;


--
-- Name: COLUMN auth_action_tokens.user_uid; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(user_uid),INSERT(user_uid) ON TABLE axiora.auth_action_tokens TO axiora_auth;


--
-- Name: COLUMN auth_action_tokens.purpose; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(purpose),INSERT(purpose) ON TABLE axiora.auth_action_tokens TO axiora_auth;


--
-- Name: COLUMN auth_action_tokens.token_hash; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(token_hash),INSERT(token_hash) ON TABLE axiora.auth_action_tokens TO axiora_auth;


--
-- Name: COLUMN auth_action_tokens.expires_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(expires_at),INSERT(expires_at) ON TABLE axiora.auth_action_tokens TO axiora_auth;


--
-- Name: COLUMN auth_action_tokens.created_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(created_at),INSERT(created_at) ON TABLE axiora.auth_action_tokens TO axiora_auth;


--
-- Name: COLUMN auth_action_tokens.consumed_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(consumed_at),INSERT(consumed_at),UPDATE(consumed_at) ON TABLE axiora.auth_action_tokens TO axiora_auth;


--
-- Name: COLUMN auth_credentials.user_uid; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(user_uid),INSERT(user_uid) ON TABLE axiora.auth_credentials TO axiora_auth;


--
-- Name: COLUMN auth_credentials.password_hash; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(password_hash),INSERT(password_hash),UPDATE(password_hash) ON TABLE axiora.auth_credentials TO axiora_auth;


--
-- Name: COLUMN auth_credentials.password_changed_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(password_changed_at),INSERT(password_changed_at),UPDATE(password_changed_at) ON TABLE axiora.auth_credentials TO axiora_auth;


--
-- Name: COLUMN auth_sessions.id; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(id),INSERT(id) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.user_uid; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(user_uid),INSERT(user_uid) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.refresh_hash; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(refresh_hash),INSERT(refresh_hash) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.family_id; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(family_id),INSERT(family_id) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.replaced_by; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(replaced_by),INSERT(replaced_by),UPDATE(replaced_by) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.expires_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(expires_at),INSERT(expires_at) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.created_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(created_at),INSERT(created_at) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.revoked_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(revoked_at),INSERT(revoked_at),UPDATE(revoked_at) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.mfa_verified_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(mfa_verified_at),INSERT(mfa_verified_at),UPDATE(mfa_verified_at) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.auth_time; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(auth_time),INSERT(auth_time),UPDATE(auth_time) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: COLUMN auth_sessions.auth_version; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(auth_version),INSERT(auth_version) ON TABLE axiora.auth_sessions TO axiora_auth;


--
-- Name: TABLE circumstances; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT ON TABLE axiora.circumstances TO axiora_app;


--
-- Name: TABLE constat_corrections; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT ON TABLE axiora.constat_corrections TO axiora_app;


--
-- Name: COLUMN constat_corrections.resolved_by; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT UPDATE(resolved_by) ON TABLE axiora.constat_corrections TO axiora_app;


--
-- Name: COLUMN constat_corrections.resolved_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT UPDATE(resolved_at) ON TABLE axiora.constat_corrections TO axiora_app;


--
-- Name: COLUMN constat_corrections.resolved_revision; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT UPDATE(resolved_revision) ON TABLE axiora.constat_corrections TO axiora_app;


--
-- Name: TABLE constat_party_circumstances; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE axiora.constat_party_circumstances TO axiora_app;


--
-- Name: TABLE constat_revisions; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT ON TABLE axiora.constat_revisions TO axiora_app;


--
-- Name: TABLE constat_scan_links; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE axiora.constat_scan_links TO axiora_app;


--
-- Name: TABLE constat_witnesses; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE axiora.constat_witnesses TO axiora_app;


--
-- Name: TABLE document_scans; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.document_scans TO axiora_app;


--
-- Name: TABLE driver_profiles; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.driver_profiles TO axiora_app;


--
-- Name: TABLE evidence_files; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT ON TABLE axiora.evidence_files TO axiora_app;


--
-- Name: COLUMN evidence_files.state; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT UPDATE(state) ON TABLE axiora.evidence_files TO axiora_app;


--
-- Name: TABLE insurance_change_requests; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.insurance_change_requests TO axiora_app;


--
-- Name: TABLE insurance_profiles; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.insurance_profiles TO axiora_app;


--
-- Name: TABLE insurance_user_links; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.insurance_user_links TO axiora_app;


--
-- Name: TABLE notifications; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT ON TABLE axiora.notifications TO axiora_app;


--
-- Name: COLUMN notifications.read_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT UPDATE(read_at) ON TABLE axiora.notifications TO axiora_app;


--
-- Name: TABLE official_form_parties; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.official_form_parties TO axiora_app;


--
-- Name: TABLE official_forms; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.official_forms TO axiora_app;


--
-- Name: TABLE outbox_events; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.outbox_events TO axiora_app;


--
-- Name: TABLE scan_profile_links; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.scan_profile_links TO axiora_app;


--
-- Name: TABLE user_primary_profiles; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.user_primary_profiles TO axiora_app;


--
-- Name: TABLE users; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT ON TABLE axiora.users TO axiora_app;


--
-- Name: COLUMN users.uid; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(uid),INSERT(uid) ON TABLE axiora.users TO axiora_auth;


--
-- Name: COLUMN users.email; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(email),INSERT(email) ON TABLE axiora.users TO axiora_auth;


--
-- Name: COLUMN users.email_normalized; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(email_normalized),INSERT(email_normalized) ON TABLE axiora.users TO axiora_auth;


--
-- Name: COLUMN users.email_verified_at; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(email_verified_at) ON TABLE axiora.users TO axiora_auth;


--
-- Name: COLUMN users.role; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(role) ON TABLE axiora.users TO axiora_auth;


--
-- Name: COLUMN users.account_status; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(account_status) ON TABLE axiora.users TO axiora_auth;


--
-- Name: COLUMN users.auth_version; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT(auth_version),UPDATE(auth_version) ON TABLE axiora.users TO axiora_auth;


--
-- Name: TABLE vehicle_profiles; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT,UPDATE ON TABLE axiora.vehicle_profiles TO axiora_app;


--
-- Name: TABLE workflow_events; Type: ACL; Schema: axiora; Owner: axiora_owner
--

GRANT SELECT,INSERT ON TABLE axiora.workflow_events TO axiora_app;


--
-- PostgreSQL database dump complete
--

\unrestrict XwuJ4QCb7rgoa0GDQO3zrbazXoep02ZoPtQnrM96K3iqN0pE4wtbv5BU22DhEMG

