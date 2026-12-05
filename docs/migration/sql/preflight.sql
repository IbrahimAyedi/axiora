-- Read-only. Run as axiora_owner, with psql -X -W; no passwords in SQL.
\set ON_ERROR_STOP on
BEGIN READ ONLY;
SELECT current_database() AS database, current_user AS role, version(),
 inet_server_addr() AS server_address, inet_server_port() AS server_port,
 pg_encoding_to_char(encoding) AS encoding, pg_get_userbyid(datdba) AS owner
 FROM pg_database WHERE datname = current_database();
SELECT rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole, rolreplication, rolbypassrls
 FROM pg_roles WHERE rolname IN ('axiora_owner','axiora_app','axiora_auth');
SELECT has_database_privilege('axiora_app',current_database(),'CONNECT') AS app_connect,
 has_database_privilege('axiora_app',current_database(),'CREATE') AS app_database_create,
 has_database_privilege('axiora_app',current_database(),'TEMP') AS app_temp,
 pg_has_role('axiora_app','axiora_owner','MEMBER') AS app_member_owner;
SELECT has_database_privilege('axiora_auth',current_database(),'CONNECT') AS auth_connect,
 has_database_privilege('axiora_auth',current_database(),'CREATE') AS auth_database_create,
 has_database_privilege('axiora_auth',current_database(),'TEMP') AS auth_temp,
 pg_has_role('axiora_auth','axiora_owner','MEMBER') AS auth_member_owner,
 pg_has_role('axiora_auth','axiora_app','MEMBER') AS auth_member_app;
SELECT nspname, pg_get_userbyid(nspowner) AS owner,
 has_schema_privilege('axiora_app',oid,'CREATE') AS app_create
 FROM pg_namespace WHERE nspname NOT LIKE 'pg_%' AND nspname <> 'information_schema';
SELECT nspname, has_schema_privilege('axiora_auth',oid,'CREATE') AS auth_create
 FROM pg_namespace WHERE nspname NOT LIKE 'pg_%' AND nspname <> 'information_schema';
SELECT n.nspname, c.relname, c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema' ORDER BY 1,2;
SELECT extname, extversion FROM pg_extension ORDER BY extname;
COMMIT;
