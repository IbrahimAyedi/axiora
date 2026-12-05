\set ON_ERROR_STOP on
BEGIN READ ONLY;
DO $$ BEGIN
 IF current_user <> 'axiora_auth' OR current_database() <> 'DBAXIORA'
 OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet OR inet_server_port() IS DISTINCT FROM 5432 THEN
  RAISE EXCEPTION 'Wrong local authentication connection';
 END IF;
 IF has_database_privilege(current_database(),'CREATE') OR has_database_privilege(current_database(),'TEMP')
 OR has_schema_privilege('axiora','CREATE') OR pg_has_role(current_user,'axiora_owner','MEMBER')
 OR pg_has_role(current_user,'axiora_app','MEMBER') THEN
  RAISE EXCEPTION 'Authentication runtime has excessive privileges';
 END IF;
END $$;
SELECT current_database(), current_user, inet_server_addr(), inet_server_port();
SELECT has_column_privilege('axiora.auth_credentials','password_hash','SELECT') AS password_hash_read,
 has_column_privilege('axiora.auth_credentials','password_hash','UPDATE') AS password_hash_update,
 has_column_privilege('axiora.admin_mfa_factors','secret_ciphertext','SELECT') AS mfa_secret_read,
 has_column_privilege('axiora.admin_mfa_recovery_codes','code_hash','SELECT') AS recovery_hash_read;
COMMIT;
