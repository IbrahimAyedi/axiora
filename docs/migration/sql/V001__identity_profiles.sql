-- PostgreSQL 17. Execute only through apply.ps1, as axiora_owner.
CREATE SCHEMA axiora AUTHORIZATION axiora_owner;
SET LOCAL search_path = axiora, pg_catalog;
CREATE TABLE schema_migrations (
 version integer PRIMARY KEY, filename text NOT NULL UNIQUE,
 sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
 applied_at timestamptz NOT NULL DEFAULT clock_timestamp(), applied_by text NOT NULL DEFAULT session_user
);
CREATE TABLE users (
 uid text PRIMARY KEY CHECK (length(btrim(uid)) > 0), email text,
 email_normalized text UNIQUE, email_verified_at timestamptz,
 first_name text, last_name text, full_name text, phone text, preferred_language text,
 role text NOT NULL DEFAULT 'user' CHECK (role IN ('user','admin')),
 account_status text NOT NULL DEFAULT 'active' CHECK (account_status IN ('active','disabled')),
 auth_version integer NOT NULL DEFAULT 1 CHECK (auth_version > 0),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK (email_normalized IS NULL OR length(btrim(email_normalized)) > 0)
);
CREATE TABLE evidence_files (
 id uuid PRIMARY KEY, owner_uid text NOT NULL REFERENCES users,
 storage_provider text NOT NULL CHECK (storage_provider IN ('local','firebase','legacy')),
 storage_key text NOT NULL UNIQUE CHECK (length(btrim(storage_key)) > 0),
 sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'), byte_length bigint NOT NULL CHECK (byte_length > 0),
 content_type text NOT NULL, evidence_version integer NOT NULL CHECK (evidence_version > 0),
 state text NOT NULL CHECK (state IN ('staging','ready','quarantined')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), UNIQUE (owner_uid,id)
);
CREATE TABLE document_scans (
 owner_uid text NOT NULL REFERENCES users, id text NOT NULL CHECK (length(btrim(id)) > 0),
 scan_type text NOT NULL CHECK (scan_type IN ('insurance','carte_grise','driver_license','vehicle_photo','other')),
 processing_status text NOT NULL DEFAULT 'pending' CHECK (processing_status IN ('pending','processing','completed','failed')),
 upload_status text NOT NULL DEFAULT 'local' CHECK (upload_status IN ('local','uploading','uploaded','failed')),
 source text, notes text, error_code text, processed_at timestamptz, file_id uuid,
 legacy_file_url text, legacy_thumbnail_url text, legacy_cloudinary_public_id text,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (owner_uid,id), FOREIGN KEY (owner_uid,file_id) REFERENCES evidence_files(owner_uid,id)
);
CREATE TABLE driver_profiles (
 owner_uid text NOT NULL REFERENCES users, id text NOT NULL,
 full_name text, first_name text, last_name text, license_number text, birth_place text, national_id text,
 phone_number text, address text, license_category text, date_of_birth date, license_issue_date date, license_expiry_date date,
 document_scan_id text, 
 verification_status text NOT NULL DEFAULT 'unverified' CHECK (verification_status IN ('unverified','extracted','confirmed')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (owner_uid,id), FOREIGN KEY (owner_uid,document_scan_id) REFERENCES document_scans(owner_uid,id),
 CHECK (license_expiry_date >= license_issue_date)
);
CREATE TABLE insurance_profiles (
 owner_uid text NOT NULL REFERENCES users, id text NOT NULL, contract_number text, company_name text,
 attestation_number text, company_code text, insured_full_name text, insured_address text, contract_type text,
 usage text, intermediary_number text, class_number text, start_date date, end_date date, issue_date date,
 issue_time text, issue_place text, agency text, assistance_name text, assistance_phone text, assistance_whatsapp text,
 vehicle_make text, vehicle_model_or_type text, vehicle_serial_number text, vehicle_registration text,
 fiscal_power text, engine_capacity text, remarks text, document_scan_id text,
 
 verification_status text NOT NULL DEFAULT 'unverified' CHECK (verification_status IN ('unverified','extracted','confirmed')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (owner_uid,id), FOREIGN KEY (owner_uid,document_scan_id) REFERENCES document_scans(owner_uid,id), CHECK (end_date >= start_date)
);
CREATE TABLE vehicle_profiles (
 owner_uid text NOT NULL REFERENCES users, id text NOT NULL, insurance_profile_id text,
 plate_number text, vin text, brand text, model text, color text, first_registration_date date, document_scan_id text,
 
 verification_status text NOT NULL DEFAULT 'unverified' CHECK (verification_status IN ('unverified','extracted','confirmed')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (owner_uid,id), FOREIGN KEY (owner_uid,document_scan_id) REFERENCES document_scans(owner_uid,id),
 FOREIGN KEY (owner_uid,insurance_profile_id) REFERENCES insurance_profiles(owner_uid,id)
);
CREATE TABLE user_primary_profiles (
 owner_uid text PRIMARY KEY REFERENCES users, driver_profile_id text, vehicle_profile_id text, insurance_profile_id text,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY (owner_uid,driver_profile_id) REFERENCES driver_profiles(owner_uid,id),
 FOREIGN KEY (owner_uid,vehicle_profile_id) REFERENCES vehicle_profiles(owner_uid,id),
 FOREIGN KEY (owner_uid,insurance_profile_id) REFERENCES insurance_profiles(owner_uid,id)
);
CREATE TABLE insurance_user_links (
 normalized_number text PRIMARY KEY CHECK (length(btrim(normalized_number)) > 0),
 original_number text, owner_uid text NOT NULL REFERENCES users,
 status text NOT NULL CHECK (status IN ('active','changed')),
 replaced_by text REFERENCES insurance_user_links, changed_by_request_id text, changed_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((status = 'active' AND replaced_by IS NULL AND changed_at IS NULL AND changed_by_request_id IS NULL)
 OR (status = 'changed' AND replaced_by IS NOT NULL AND changed_at IS NOT NULL AND changed_by_request_id IS NOT NULL)),
 CHECK (replaced_by IS NULL OR replaced_by <> normalized_number)
);
CREATE TABLE insurance_change_requests (
 id text PRIMARY KEY, user_uid text NOT NULL REFERENCES users,
 old_normalized_number text NOT NULL REFERENCES insurance_user_links,
 requested_normalized_number text NOT NULL CHECK (length(btrim(requested_normalized_number)) > 0),
 user_email_snapshot text, user_full_name_snapshot text, reason text,
 status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected')),
 reviewed_by text REFERENCES users, reviewed_at timestamptz, admin_comment text,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((status = 'pending' AND reviewed_by IS NULL AND reviewed_at IS NULL)
 OR (status <> 'pending' AND reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL))
);
ALTER TABLE insurance_user_links ADD CONSTRAINT insurance_link_change_fk
 FOREIGN KEY (changed_by_request_id) REFERENCES insurance_change_requests(id) DEFERRABLE INITIALLY DEFERRED;
CREATE TABLE scan_profile_links (
 owner_uid text NOT NULL, scan_id text NOT NULL, driver_profile_id text, vehicle_profile_id text, insurance_profile_id text,
 PRIMARY KEY (owner_uid,scan_id), FOREIGN KEY (owner_uid,scan_id) REFERENCES document_scans(owner_uid,id),
 FOREIGN KEY (owner_uid,driver_profile_id) REFERENCES driver_profiles(owner_uid,id),
 FOREIGN KEY (owner_uid,vehicle_profile_id) REFERENCES vehicle_profiles(owner_uid,id),
 FOREIGN KEY (owner_uid,insurance_profile_id) REFERENCES insurance_profiles(owner_uid,id),
 CHECK (num_nonnulls(driver_profile_id,vehicle_profile_id,insurance_profile_id) = 1)
);
CREATE UNIQUE INDEX insurance_active_owner_idx ON insurance_user_links(owner_uid) WHERE status = 'active';
