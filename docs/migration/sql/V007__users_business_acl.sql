-- Forward only. Execute through apply.ps1 -ApplyV007ToLocalDBAXIORA.
-- No data mutation, no auth-role grant changes, no new business write grants.
DO $$
BEGIN
 IF current_database() <> 'DBAXIORA' OR current_user <> 'axiora_owner'
 OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet
 OR inet_server_port() IS DISTINCT FROM 5432
 OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999 THEN
  RAISE EXCEPTION 'V007 requires local DBAXIORA / axiora_owner / PostgreSQL 17';
 END IF;
 IF (SELECT count(*) FROM axiora.schema_migrations) <> 6
 OR EXISTS (SELECT 1 FROM axiora.schema_migrations WHERE version NOT BETWEEN 1 AND 6) THEN
  RAISE EXCEPTION 'V007 requires exactly V001-V006; never reapply';
 END IF;
 IF pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid = 'axiora.users'::regclass)) <> 'axiora_owner'
 OR EXISTS (SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member
            WHERE r.rolname IN ('axiora_app','axiora_auth')) THEN
  RAISE EXCEPTION 'Unexpected owner or runtime membership; review separately';
 END IF;
 -- PUBLIC/inherited grants must not silently defeat a direct-role REVOKE.
 IF EXISTS (SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(c.relacl) x
            WHERE c.oid = 'axiora.users'::regclass AND x.grantee = 0)
 OR EXISTS (SELECT 1 FROM pg_attribute a CROSS JOIN LATERAL aclexplode(a.attacl) x
            WHERE a.attrelid = 'axiora.users'::regclass AND x.grantee = 0) THEN
  RAISE EXCEPTION 'Unexpected PUBLIC users privilege; review separately';
 END IF;
END $$;

REVOKE INSERT, UPDATE ON TABLE axiora.users FROM axiora_app;
-- Column grants survive a table-level REVOKE. Remove them explicitly too.
REVOKE INSERT (uid,email,email_normalized,email_verified_at,first_name,last_name,full_name,
               phone,preferred_language,role,account_status,auth_version,created_at,updated_at),
       UPDATE (uid,email,email_normalized,email_verified_at,first_name,last_name,full_name,
               phone,preferred_language,role,account_status,auth_version,created_at,updated_at)
ON TABLE axiora.users FROM axiora_app;

-- SELECT is retained for identity lookup, business joins and guard_admin_decision.
-- No implemented local business query needs INSERT/UPDATE on users.
