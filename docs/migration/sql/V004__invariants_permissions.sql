SET LOCAL search_path = axiora, pg_catalog;
-- INVOKER functions; no SECURITY DEFINER, no actor supplied via session settings.
CREATE FUNCTION touch_updated_at() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
BEGIN
 NEW.created_at := OLD.created_at;
 NEW.updated_at := clock_timestamp();
 RETURN NEW;
END $$;
CREATE FUNCTION immutable_row() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
BEGIN
 RAISE EXCEPTION 'Immutable history: %', TG_TABLE_NAME USING ERRCODE = '23514';
END $$;
CREATE FUNCTION guard_constat_transition() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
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
CREATE TRIGGER constats_transition BEFORE UPDATE ON constats FOR EACH ROW EXECUTE FUNCTION guard_constat_transition();
-- Lock the parent on child writes: concurrent aggregate operations serialize.
CREATE FUNCTION lock_constat_parent() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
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
CREATE FUNCTION check_constat_aggregate() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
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
CREATE CONSTRAINT TRIGGER constat_aggregate_check AFTER INSERT OR UPDATE ON constats
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION check_constat_aggregate();
CREATE CONSTRAINT TRIGGER party_aggregate_check AFTER INSERT OR UPDATE OR DELETE ON constat_parties
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION check_constat_aggregate();
CREATE CONSTRAINT TRIGGER correction_aggregate_check AFTER INSERT OR UPDATE OR DELETE ON constat_corrections
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION check_constat_aggregate();
CREATE CONSTRAINT TRIGGER decision_aggregate_check AFTER INSERT ON constat_admin_decisions
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION check_constat_aggregate();
CREATE CONSTRAINT TRIGGER evidence_aggregate_check AFTER INSERT OR UPDATE OR DELETE ON constat_scan_links
 DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION check_constat_aggregate();
-- Evidence identity and bytes never change after registration; quarantine is a separate state.
CREATE FUNCTION guard_evidence() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
BEGIN
 IF (NEW.id,NEW.owner_uid,NEW.storage_provider,NEW.storage_key,NEW.sha256,NEW.byte_length,NEW.content_type,NEW.evidence_version,NEW.created_at)
 IS DISTINCT FROM (OLD.id,OLD.owner_uid,OLD.storage_provider,OLD.storage_key,OLD.sha256,OLD.byte_length,OLD.content_type,OLD.evidence_version,OLD.created_at) THEN
  RAISE EXCEPTION 'Evidence metadata is immutable' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER evidence_immutable BEFORE UPDATE ON evidence_files FOR EACH ROW EXECUTE FUNCTION guard_evidence();
CREATE FUNCTION guard_insurance_review() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
BEGIN
 IF OLD.status <> 'pending' THEN RAISE EXCEPTION 'Reviewed insurance request is immutable' USING ERRCODE = '23514'; END IF;
 IF (NEW.id,NEW.user_uid,NEW.old_normalized_number,NEW.requested_normalized_number,NEW.created_at)
 IS DISTINCT FROM (OLD.id,OLD.user_uid,OLD.old_normalized_number,OLD.requested_normalized_number,OLD.created_at) THEN
  RAISE EXCEPTION 'Insurance request identity is immutable' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER insurance_review BEFORE UPDATE ON insurance_change_requests FOR EACH ROW EXECUTE FUNCTION guard_insurance_review();
CREATE FUNCTION guard_admin_decision() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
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
CREATE TRIGGER admin_decision_reviewer BEFORE INSERT ON constat_admin_decisions FOR EACH ROW EXECUTE FUNCTION guard_admin_decision();
CREATE FUNCTION guard_correction_resolution() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
BEGIN
 IF OLD.resolved_at IS NOT NULL THEN
  RAISE EXCEPTION 'Resolved correction is immutable' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER correction_resolution BEFORE UPDATE ON constat_corrections FOR EACH ROW EXECUTE FUNCTION guard_correction_resolution();
CREATE FUNCTION guard_scan_file() RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, axiora AS $$
BEGIN
 IF (NEW.owner_uid,NEW.id) IS DISTINCT FROM (OLD.owner_uid,OLD.id)
 OR (OLD.file_id IS NOT NULL AND NEW.file_id IS DISTINCT FROM OLD.file_id) THEN
  RAISE EXCEPTION 'Scan identity and registered file are immutable; create a new scan' USING ERRCODE = '23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER scan_file_identity BEFORE UPDATE ON document_scans FOR EACH ROW EXECUTE FUNCTION guard_scan_file();
-- Grants enumerate runtime operations. UUIDs are provided by the backend: no sequences.
REVOKE ALL ON SCHEMA axiora FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA axiora FROM PUBLIC, axiora_app, axiora_auth;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA axiora FROM PUBLIC, axiora_app, axiora_auth;
ALTER DEFAULT PRIVILEGES FOR ROLE axiora_owner IN SCHEMA axiora REVOKE ALL ON TABLES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE axiora_owner IN SCHEMA axiora REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE axiora_owner IN SCHEMA axiora REVOKE ALL ON SEQUENCES FROM PUBLIC;
GRANT USAGE ON SCHEMA axiora TO axiora_app;
GRANT SELECT, INSERT, UPDATE ON users, driver_profiles, vehicle_profiles, insurance_profiles,
 user_primary_profiles, insurance_user_links, insurance_change_requests, document_scans, scan_profile_links,
 constats, constat_parties, official_forms, official_form_parties, constat_party_circumstances, constat_witnesses,
 constat_scan_links, ai_analyses, outbox_events TO axiora_app;
GRANT SELECT, INSERT ON evidence_files, constat_revisions, constat_admin_decisions, workflow_events, api_idempotency, notifications TO axiora_app;
GRANT UPDATE (state) ON evidence_files TO axiora_app;
GRANT UPDATE (read_at) ON notifications TO axiora_app;
GRANT SELECT, INSERT ON constat_corrections TO axiora_app;
GRANT UPDATE (resolved_by,resolved_at,resolved_revision) ON constat_corrections TO axiora_app;
GRANT SELECT ON circumstances, admin_constat_queue TO axiora_app;
-- Mutable membership rows must be replaceable when boxes/photos/witnesses are edited.
-- Parent-lock triggers reject edits after a final B response; actor/field ACL belongs to the API.
GRANT DELETE ON constat_party_circumstances, constat_witnesses, constat_scan_links TO axiora_app;
-- No aggregate/history/file DELETE; no TRUNCATE / REFERENCES / TRIGGER / sequence / ledger access.
-- Authentication is isolated from business access. The auth service may handle secrets,
-- but receives only the columns required for authentication, rotation and revocation.
GRANT USAGE ON SCHEMA axiora TO axiora_auth;
GRANT SELECT (uid,email,email_normalized,email_verified_at,role,account_status,auth_version),
 UPDATE (auth_version) ON users TO axiora_auth;
GRANT SELECT (user_uid,password_hash,password_changed_at),
 INSERT (user_uid,password_hash,password_changed_at),
 UPDATE (password_hash,password_changed_at) ON auth_credentials TO axiora_auth;
GRANT SELECT (id,user_uid,refresh_hash,family_id,replaced_by,expires_at,created_at,revoked_at,
 mfa_verified_at,auth_time,auth_version),
 INSERT (id,user_uid,refresh_hash,family_id,replaced_by,expires_at,created_at,revoked_at,
 mfa_verified_at,auth_time,auth_version),
 UPDATE (replaced_by,revoked_at,mfa_verified_at,auth_time) ON auth_sessions TO axiora_auth;
GRANT SELECT (id,user_uid,purpose,token_hash,expires_at,created_at,consumed_at),
 INSERT (id,user_uid,purpose,token_hash,expires_at,created_at,consumed_at),
 UPDATE (consumed_at) ON auth_action_tokens TO axiora_auth;
GRANT SELECT (id,user_uid,secret_ciphertext,key_version,confirmed_at,revoked_at,last_accepted_step,created_at),
 INSERT (id,user_uid,secret_ciphertext,key_version,confirmed_at,revoked_at,last_accepted_step,created_at),
 UPDATE (secret_ciphertext,key_version,confirmed_at,revoked_at,last_accepted_step) ON admin_mfa_factors TO axiora_auth;
GRANT SELECT (factor_id,id,code_hash,used_at,created_at),
 INSERT (factor_id,id,code_hash,used_at,created_at),
 UPDATE (used_at) ON admin_mfa_recovery_codes TO axiora_auth;
