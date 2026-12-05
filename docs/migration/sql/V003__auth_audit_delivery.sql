SET LOCAL search_path = axiora, pg_catalog;
CREATE TABLE auth_credentials (
 user_uid text PRIMARY KEY REFERENCES users,
 password_hash text NOT NULL CHECK (password_hash LIKE '$argon2id$%'), password_changed_at timestamptz NOT NULL
);
CREATE TABLE auth_sessions (
 id uuid PRIMARY KEY, user_uid text NOT NULL REFERENCES users, refresh_hash text NOT NULL UNIQUE,
 family_id uuid NOT NULL, replaced_by uuid, expires_at timestamptz NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), revoked_at timestamptz, mfa_verified_at timestamptz, auth_time timestamptz,
 auth_version integer NOT NULL CHECK (auth_version > 0), UNIQUE (user_uid,id),
 FOREIGN KEY (user_uid,replaced_by) REFERENCES auth_sessions(user_uid,id), CHECK (replaced_by IS NULL OR replaced_by <> id),
 CHECK (expires_at > created_at)
);
CREATE TABLE auth_action_tokens (
 id uuid PRIMARY KEY, user_uid text NOT NULL REFERENCES users,
 purpose text NOT NULL CHECK (purpose IN ('verify_email','reset_password')), token_hash text NOT NULL UNIQUE,
 expires_at timestamptz NOT NULL, created_at timestamptz NOT NULL DEFAULT clock_timestamp(), consumed_at timestamptz,
 CHECK (expires_at > created_at)
);
CREATE TABLE admin_mfa_factors (
 id uuid PRIMARY KEY, user_uid text NOT NULL REFERENCES users, secret_ciphertext bytea NOT NULL,
 key_version text NOT NULL, confirmed_at timestamptz, revoked_at timestamptz, last_accepted_step bigint CHECK (last_accepted_step >= 0),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE admin_mfa_recovery_codes (
 factor_id uuid NOT NULL REFERENCES admin_mfa_factors, id uuid NOT NULL, code_hash text NOT NULL,
 used_at timestamptz, created_at timestamptz NOT NULL DEFAULT clock_timestamp(), PRIMARY KEY (factor_id,id)
);
CREATE TABLE api_idempotency (
 id uuid PRIMARY KEY, actor_uid text NOT NULL REFERENCES users, operation text NOT NULL, request_key text NOT NULL,
 request_sha256 text NOT NULL CHECK (request_sha256 ~ '^[0-9a-f]{64}$'), owner_uid text, constat_id text,
 response_status integer NOT NULL CHECK (response_status BETWEEN 100 AND 599), response_body jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), expires_at timestamptz,
 UNIQUE (actor_uid,operation,request_key),
 FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id) MATCH FULL,
 CHECK (length(btrim(operation)) > 0 AND length(btrim(request_key)) > 0)
);
CREATE TABLE constat_admin_decisions (
 owner_uid text NOT NULL, constat_id text NOT NULL, revision integer NOT NULL,
 decision text NOT NULL CHECK (decision IN ('approved','rejected')), comment text,
 reviewed_by text NOT NULL REFERENCES users, reviewed_at timestamptz NOT NULL,
 idempotency_record_id uuid NOT NULL REFERENCES api_idempotency,
 PRIMARY KEY (owner_uid,constat_id), FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id),
 FOREIGN KEY (owner_uid,constat_id,revision) REFERENCES constat_revisions(owner_uid,constat_id,revision),
 CHECK (decision <> 'rejected' OR (comment IS NOT NULL AND length(btrim(comment)) > 0))
);
CREATE TABLE workflow_events (
 id uuid PRIMARY KEY, owner_uid text, constat_id text, insurance_request_id text REFERENCES insurance_change_requests,
 actor_uid text REFERENCES users, event_type text NOT NULL, aggregate_version integer NOT NULL CHECK (aggregate_version > 0),
 from_state text, to_state text, metadata jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(metadata) = 'object'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id) MATCH FULL,
 UNIQUE (owner_uid,constat_id,aggregate_version)
);
CREATE TABLE notifications (
 recipient_uid text NOT NULL REFERENCES users, id text NOT NULL, type text NOT NULL, title text NOT NULL, body text NOT NULL,
 owner_uid text, constat_id text, insurance_request_id text REFERENCES insurance_change_requests,
 event_id uuid REFERENCES workflow_events, cycle integer CHECK (cycle > 0), read_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), PRIMARY KEY (recipient_uid,id), UNIQUE (recipient_uid,event_id),
 FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id) MATCH FULL
);
CREATE TABLE outbox_events (
 id uuid PRIMARY KEY, deduplication_key text NOT NULL UNIQUE, event_type text NOT NULL,
 payload jsonb NOT NULL CHECK (jsonb_typeof(payload) = 'object'),
 status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','processing','completed','failed')),
 attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0), available_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 lease_until timestamptz, completed_at timestamptz, last_error_code text,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((status = 'processing') = (lease_until IS NOT NULL)),
 CHECK ((status = 'completed') = (completed_at IS NOT NULL))
);
-- Admin state is derived from the immutable decision; never a second writable flag.
CREATE VIEW admin_constat_queue AS
 SELECT c.*, b.user_uid AS approver_uid, b.confirmed_at, b.confirmed_revision,
 d.decision AS admin_review_status, d.comment AS admin_review_comment, d.reviewed_by, d.reviewed_at,
 'users/' || c.owner_uid || '/constats/' || c.id AS source_master_path
 FROM constats c JOIN constat_parties b ON (b.owner_uid,b.constat_id,b.side) = (c.owner_uid,c.id,'B')
 LEFT JOIN constat_admin_decisions d ON (d.owner_uid,d.constat_id) = (c.owner_uid,c.id)
 WHERE c.status = 'submitted' AND c.approval_status = 'accepted' AND b.confirmed_revision = c.current_revision;
