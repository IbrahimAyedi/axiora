SET LOCAL search_path = axiora, pg_catalog;
CREATE TABLE constats (
 owner_uid text NOT NULL REFERENCES users, id text NOT NULL, reference_number text, client_request_id text,
 status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','submitted')),
 approval_status text NOT NULL DEFAULT 'none' CHECK (approval_status IN ('none','pending','accepted','rejected','correction')),
 accident_at timestamptz, accident_location text, accident_description text, notes text,
 latitude double precision, longitude double precision, is_auto_filled boolean NOT NULL DEFAULT false,
 submitted_at timestamptz, approval_requested_at timestamptz, approval_responded_at timestamptz,
 approval_response text CHECK (approval_response IN ('accepted','rejected')), target_insurance_number text,
 version integer NOT NULL DEFAULT 1 CHECK (version > 0), current_revision integer NOT NULL DEFAULT 0 CHECK (current_revision >= 0),
 schema_version integer NOT NULL DEFAULT 1 CHECK (schema_version > 0), extracted_entities jsonb,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (owner_uid,id),
 CHECK ((latitude IS NULL AND longitude IS NULL) OR (latitude IS NOT NULL AND longitude IS NOT NULL AND latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180)),
 CHECK ((status = 'draft' AND approval_status = 'none' AND submitted_at IS NULL)
 OR (status = 'submitted' AND submitted_at IS NOT NULL AND client_request_id IS NOT NULL AND length(btrim(client_request_id)) > 0 AND current_revision > 0)),
 CHECK (extracted_entities IS NULL OR jsonb_typeof(extracted_entities) = 'array')
 ,CHECK ((approval_status IN ('none','pending','correction') AND approval_response IS NULL AND approval_responded_at IS NULL)
 OR (approval_status IN ('accepted','rejected') AND approval_response IS NOT NULL AND approval_response = approval_status AND approval_responded_at IS NOT NULL))
);
CREATE TABLE constat_revisions (
 owner_uid text NOT NULL, constat_id text NOT NULL, revision integer NOT NULL CHECK (revision >= 0),
 content jsonb NOT NULL CHECK (jsonb_typeof(content) = 'object'), schema_version integer NOT NULL CHECK (schema_version > 0),
 content_sha256 text NOT NULL CHECK (content_sha256 ~ '^[0-9a-f]{64}$'), created_by text NOT NULL REFERENCES users,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), PRIMARY KEY (owner_uid,constat_id,revision),
 FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id)
);
ALTER TABLE constats ADD CONSTRAINT constat_current_revision_fk FOREIGN KEY (owner_uid,id,current_revision)
 REFERENCES constat_revisions(owner_uid,constat_id,revision) DEFERRABLE INITIALLY DEFERRED;
CREATE TABLE constat_parties (
 owner_uid text NOT NULL, constat_id text NOT NULL, side text NOT NULL CHECK (side IN ('A','B')),
 user_uid text REFERENCES users, profile_owner_uid text REFERENCES users,
 driver_profile_id text, vehicle_profile_id text, insurance_profile_id text,
 driver_snapshot jsonb, vehicle_snapshot jsonb, insurance_snapshot jsonb, target_insurance_snapshot jsonb, confirmed_insurance_snapshot jsonb,
 completed_at timestamptz, confirmed_at timestamptz, rejected_at timestamptz, reconfirmed_at timestamptz,
 completed_by text REFERENCES users, confirmed_by text REFERENCES users, rejected_by text REFERENCES users,
 confirmed_revision integer, rejection_reason text,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (owner_uid,constat_id,side), FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id),
 FOREIGN KEY (profile_owner_uid,driver_profile_id) REFERENCES driver_profiles(owner_uid,id),
 FOREIGN KEY (profile_owner_uid,vehicle_profile_id) REFERENCES vehicle_profiles(owner_uid,id),
 FOREIGN KEY (profile_owner_uid,insurance_profile_id) REFERENCES insurance_profiles(owner_uid,id),
 FOREIGN KEY (owner_uid,constat_id,confirmed_revision) REFERENCES constat_revisions(owner_uid,constat_id,revision),
 CHECK ((side = 'A' AND user_uid IS NOT NULL AND user_uid = owner_uid) OR (side = 'B' AND (user_uid IS NULL OR user_uid <> owner_uid))),
 CHECK (profile_owner_uid IS NULL OR (user_uid IS NOT NULL AND profile_owner_uid = user_uid)),
 CHECK (num_nonnulls(driver_profile_id,vehicle_profile_id,insurance_profile_id) = 0 OR profile_owner_uid IS NOT NULL),
 CHECK ((completed_at IS NULL AND completed_by IS NULL) OR (completed_at IS NOT NULL AND completed_by IS NOT NULL AND user_uid IS NOT NULL AND completed_by = user_uid)),
 CHECK ((confirmed_at IS NULL AND confirmed_by IS NULL AND confirmed_revision IS NULL)
 OR (confirmed_at IS NOT NULL AND confirmed_by IS NOT NULL AND confirmed_revision IS NOT NULL AND user_uid IS NOT NULL AND confirmed_by = user_uid)),
 CHECK ((rejected_at IS NULL AND rejected_by IS NULL AND rejection_reason IS NULL)
 OR (rejected_at IS NOT NULL AND rejected_by IS NOT NULL AND user_uid IS NOT NULL AND rejected_by = user_uid AND rejection_reason IS NOT NULL AND length(btrim(rejection_reason)) > 0)),
 CHECK (confirmed_at IS NULL OR rejected_at IS NULL)
);
CREATE TABLE constat_corrections (
 owner_uid text NOT NULL, constat_id text NOT NULL, id text NOT NULL,
 cycle integer NOT NULL CHECK (cycle > 0), requested_by text NOT NULL REFERENCES users,
 reason text NOT NULL CHECK (length(btrim(reason)) > 0), requested_at timestamptz NOT NULL,
 resolved_by text REFERENCES users, resolved_at timestamptz, base_revision integer NOT NULL, resolved_revision integer,
 PRIMARY KEY (owner_uid,constat_id,id), UNIQUE (owner_uid,constat_id,cycle),
 FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id),
 FOREIGN KEY (owner_uid,constat_id,base_revision) REFERENCES constat_revisions(owner_uid,constat_id,revision),
 FOREIGN KEY (owner_uid,constat_id,resolved_revision) REFERENCES constat_revisions(owner_uid,constat_id,revision),
 CHECK ((resolved_at IS NULL AND resolved_by IS NULL AND resolved_revision IS NULL)
 OR (resolved_at IS NOT NULL AND resolved_by IS NOT NULL AND resolved_revision IS NOT NULL AND resolved_at >= requested_at AND resolved_revision > base_revision))
);
CREATE UNIQUE INDEX correction_open_idx ON constat_corrections(owner_uid,constat_id) WHERE resolved_at IS NULL;
CREATE TABLE official_forms (
 owner_uid text NOT NULL, constat_id text NOT NULL, schema_version integer NOT NULL CHECK (schema_version > 0),
 has_injuries boolean NOT NULL DEFAULT false, has_other_material_damage boolean NOT NULL DEFAULT false,
 sketch jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(sketch) = 'array'),
 complementary jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(complementary) = 'object'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (owner_uid,constat_id), FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id)
);
CREATE TABLE official_form_parties (
 owner_uid text NOT NULL, constat_id text NOT NULL, side text NOT NULL,
 driver_first_name text, driver_last_name text, driver_full_name text, driver_address text, license_number text, license_issue_date date,
 insured_first_name text, insured_last_name text, insured_address text, insured_phone_number text, insured_profession text,
 plate_number text, brand text, vehicle_type_or_model text, coming_from text, going_to text, company_name text, insurance_number text, agency text,
 insurance_valid_from date, insurance_valid_to date, initial_impact_x double precision, initial_impact_y double precision,
 apparent_damage text, observations text,
 signature jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(signature) = 'array'),
 owner_details jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(owner_details) = 'object'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (owner_uid,constat_id,side), FOREIGN KEY (owner_uid,constat_id,side) REFERENCES constat_parties(owner_uid,constat_id,side),
 FOREIGN KEY (owner_uid,constat_id) REFERENCES official_forms(owner_uid,constat_id),
 CHECK (insurance_valid_to >= insurance_valid_from),
 CHECK ((initial_impact_x IS NULL AND initial_impact_y IS NULL) OR (initial_impact_x IS NOT NULL AND initial_impact_y IS NOT NULL AND initial_impact_x BETWEEN 0 AND 1 AND initial_impact_y BETWEEN 0 AND 1))
);
CREATE TABLE circumstances (
 code text PRIMARY KEY, sort_order integer NOT NULL UNIQUE CHECK (sort_order BETWEEN 1 AND 17), label_fr text NOT NULL
);
CREATE TABLE constat_party_circumstances (
 owner_uid text NOT NULL, constat_id text NOT NULL, side text NOT NULL, circumstance_code text NOT NULL REFERENCES circumstances,
 PRIMARY KEY (owner_uid,constat_id,side,circumstance_code),
 FOREIGN KEY (owner_uid,constat_id,side) REFERENCES official_form_parties(owner_uid,constat_id,side)
);
CREATE TABLE constat_witnesses (
 owner_uid text NOT NULL, constat_id text NOT NULL, position integer NOT NULL CHECK (position >= 0),
 name text, address text, phone_number text, passenger_of text NOT NULL DEFAULT 'none' CHECK (passenger_of IN ('none','A','B')),
 PRIMARY KEY (owner_uid,constat_id,position), FOREIGN KEY (owner_uid,constat_id) REFERENCES official_forms(owner_uid,constat_id)
);
CREATE TABLE constat_scan_links (
 owner_uid text NOT NULL, constat_id text NOT NULL, scan_id text NOT NULL,
 purpose text NOT NULL CHECK (purpose IN ('photo','supporting_document')), position integer NOT NULL CHECK (position >= 0), linked_revision integer NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), PRIMARY KEY (owner_uid,constat_id,scan_id,purpose),
 UNIQUE (owner_uid,constat_id,purpose,position), FOREIGN KEY (owner_uid,constat_id) REFERENCES constats(owner_uid,id),
 FOREIGN KEY (owner_uid,scan_id) REFERENCES document_scans(owner_uid,id),
 FOREIGN KEY (owner_uid,constat_id,linked_revision) REFERENCES constat_revisions(owner_uid,constat_id,revision)
);
CREATE TABLE ai_analyses (
 id uuid PRIMARY KEY, owner_uid text NOT NULL, scan_id text NOT NULL,
 kind text NOT NULL CHECK (kind IN ('document','damage')), request_id text,
 status text NOT NULL CHECK (status IN ('pending','processing','completed','failed')),
 engine text, model_name text, model_version text, contract_version text NOT NULL,
 confidence numeric, confidence_scale text CHECK (confidence_scale IN ('fraction','percent')),
 quality_score numeric, quality_scale text CHECK (quality_scale IN ('fraction','percent')),
 processing_ms integer CHECK (processing_ms >= 0), raw_text text,
 extracted_fields jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(extracted_fields) = 'object'),
 field_confidence jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(field_confidence) = 'object'),
 warnings jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(warnings) = 'array'),
 result jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(result) = 'object'),
 error_code text, started_at timestamptz, completed_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(), FOREIGN KEY (owner_uid,scan_id) REFERENCES document_scans(owner_uid,id),
 CHECK (confidence IS NULL OR (confidence_scale IS NOT NULL AND confidence >= 0 AND confidence <= CASE confidence_scale WHEN 'fraction' THEN 1 ELSE 100 END)),
 CHECK (quality_score IS NULL OR (quality_scale IS NOT NULL AND quality_score >= 0 AND quality_score <= CASE quality_scale WHEN 'fraction' THEN 1 ELSE 100 END)),
 CHECK (completed_at >= started_at)
);
