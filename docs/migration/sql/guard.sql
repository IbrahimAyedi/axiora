-- Called by the future runner, inside its transaction, before any DDL.
DO $$
BEGIN
 IF current_database() <> 'DBAXIORA' OR current_user <> 'axiora_owner'
 OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet OR inet_server_port() IS DISTINCT FROM 5432
 OR current_setting('server_version_num')::integer NOT BETWEEN 170000 AND 179999 THEN
  RAISE EXCEPTION 'Only DBAXIORA / axiora_owner / PostgreSQL 17 / 127.0.0.1:5432 allowed';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = current_database()
  AND pg_get_userbyid(datdba) = 'axiora_owner' AND pg_encoding_to_char(encoding) = 'UTF8') THEN
  RAISE EXCEPTION 'Expected database owner and UTF8 encoding';
 END IF;
 IF (SELECT count(*) FROM pg_roles WHERE rolname IN ('axiora_owner','axiora_app','axiora_auth')) <> 3
 OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('axiora_owner','axiora_app','axiora_auth')
  AND (rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
 OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axiora_app' AND rolcanlogin)
 OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axiora_auth' AND rolcanlogin)
 OR pg_has_role('axiora_app','axiora_owner','MEMBER')
 OR pg_has_role('axiora_auth','axiora_owner','MEMBER')
 OR pg_has_role('axiora_auth','axiora_app','MEMBER') THEN
  RAISE EXCEPTION 'Unsafe/missing roles; stop, no automatic role changes';
 END IF;
 IF NOT has_database_privilege('axiora_app',current_database(),'CONNECT')
 OR has_database_privilege('axiora_app',current_database(),'CREATE')
 OR has_database_privilege('axiora_app',current_database(),'TEMP')
 OR EXISTS (SELECT 1 FROM pg_namespace WHERE has_schema_privilege('axiora_app',oid,'CREATE')) THEN
  RAISE EXCEPTION 'Runtime must have CONNECT and no database/schema CREATE or TEMP; review existing grants separately';
 END IF;
 IF NOT has_database_privilege('axiora_auth',current_database(),'CONNECT')
 OR has_database_privilege('axiora_auth',current_database(),'CREATE')
 OR has_database_privilege('axiora_auth',current_database(),'TEMP')
 OR EXISTS (SELECT 1 FROM pg_namespace WHERE has_schema_privilege('axiora_auth',oid,'CREATE')) THEN
  RAISE EXCEPTION 'Authentication runtime must have CONNECT and no database/schema CREATE or TEMP';
 END IF;
 -- Any inherited role makes the effective DDL grant review ambiguous: require isolation.
 IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname NOT IN ('axiora_app','axiora_auth')
   AND pg_has_role('axiora_app',oid,'MEMBER'))
 OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname NOT IN ('axiora_app','axiora_auth')
   AND pg_has_role('axiora_auth',oid,'MEMBER')) THEN
  RAISE EXCEPTION 'Unexpected runtime role membership';
 END IF;
END $$;
