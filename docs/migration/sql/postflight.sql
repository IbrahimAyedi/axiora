\set ON_ERROR_STOP on
BEGIN READ ONLY;
\ir guard.sql
\ir assert_installed.sql
SELECT version, filename, sha256, applied_at, applied_by FROM axiora.schema_migrations ORDER BY version;
SELECT c.relname, c.relkind, pg_get_userbyid(c.relowner) AS owner,
 has_table_privilege('axiora_app',c.oid,'SELECT') AS app_select,
 has_table_privilege('axiora_app',c.oid,'INSERT') AS app_insert,
 has_table_privilege('axiora_app',c.oid,'UPDATE') AS app_table_update,
 has_any_column_privilege('axiora_app',c.oid,'UPDATE') AS app_column_update,
 has_table_privilege('axiora_app',c.oid,'DELETE') AS app_delete
 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'axiora' AND c.relkind IN ('r','v') ORDER BY c.relname;
SELECT current_database(), current_user, inet_server_addr(), inet_server_port();
SELECT has_table_privilege('axiora_app','axiora.auth_credentials','SELECT') AS app_auth_select_must_be_false,
 has_table_privilege('axiora_app','axiora.admin_mfa_factors','UPDATE') AS app_mfa_update_must_be_false,
 has_column_privilege('axiora_auth','axiora.auth_credentials','password_hash','SELECT') AS auth_password_hash_read,
 has_column_privilege('axiora_auth','axiora.admin_mfa_factors','secret_ciphertext','SELECT') AS auth_mfa_secret_read;
COMMIT;
