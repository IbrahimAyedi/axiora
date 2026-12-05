\set ON_ERROR_STOP on
BEGIN READ ONLY;
DO $$ BEGIN
 IF current_user <> 'axiora_app' OR current_database() <> 'DBAXIORA'
 OR inet_server_addr() IS DISTINCT FROM '127.0.0.1'::inet OR inet_server_port() IS DISTINCT FROM 5432 THEN
  RAISE EXCEPTION 'Wrong local application connection';
 END IF;
 IF has_database_privilege(current_database(),'CREATE') OR has_database_privilege(current_database(),'TEMP')
 OR has_schema_privilege('axiora','CREATE') OR pg_has_role(current_user,'axiora_owner','MEMBER') THEN
  RAISE EXCEPTION 'Runtime has excessive privileges';
 END IF;
END $$;
SELECT current_database(), current_user, inet_server_addr(), inet_server_port();
SELECT uid FROM axiora.users LIMIT 0;
SELECT owner_uid,id,admin_review_status FROM axiora.admin_constat_queue LIMIT 0;
SELECT has_table_privilege('axiora.schema_migrations','SELECT') AS ledger_read_must_be_false,
 has_table_privilege('axiora.constat_revisions','UPDATE') AS history_update_must_be_false,
 has_column_privilege('axiora.notifications','read_at','UPDATE') AS read_marker_update_must_be_true,
 has_column_privilege('axiora.notifications','body','UPDATE') AS notification_body_update_must_be_false;
COMMIT;
