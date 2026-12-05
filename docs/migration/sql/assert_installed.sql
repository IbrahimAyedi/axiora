-- Assertions only: safe in a READ ONLY transaction; also run before the future commit.
DO $$
BEGIN
 IF (SELECT count(*) FROM axiora.schema_migrations) <> 5 THEN RAISE EXCEPTION 'Expected five migration versions'; END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'axiora' AND c.relkind = 'r') <> 32 THEN RAISE EXCEPTION 'Expected 32 tables'; END IF;
 IF (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'axiora' AND c.relkind = 'v') <> 1 THEN RAISE EXCEPTION 'Expected Admin queue view'; END IF;
 IF EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'axiora' AND (pg_get_userbyid(c.relowner) <> 'axiora_owner' OR c.relkind = 'S')) THEN
  RAISE EXCEPTION 'Unexpected object owner or sequence';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'axiora' AND (pg_get_userbyid(p.proowner) <> 'axiora_owner' OR p.prosecdef
   OR has_function_privilege('axiora_app',p.oid,'EXECUTE'))) THEN
  RAISE EXCEPTION 'Unsafe function ownership/security/execute privilege';
 END IF;
 IF has_schema_privilege('axiora_app','axiora','CREATE')
 OR NOT has_schema_privilege('axiora_app','axiora','USAGE')
 OR has_table_privilege('axiora_app','axiora.schema_migrations','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
  RAISE EXCEPTION 'Unsafe schema/ledger access';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'axiora_auth' AND rolcanlogin)
 OR has_schema_privilege('axiora_auth','axiora','CREATE')
 OR NOT has_schema_privilege('axiora_auth','axiora','USAGE')
 OR EXISTS (
   SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'axiora'
   AND c.relname IN ('auth_credentials','auth_sessions','auth_action_tokens','admin_mfa_factors','admin_mfa_recovery_codes')
   AND has_table_privilege('axiora_app',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 ) THEN
  RAISE EXCEPTION 'Business runtime must not access authentication tables';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'axiora' AND c.relkind IN ('r','v')
   AND (has_table_privilege('axiora_app',c.oid,'TRUNCATE,REFERENCES,TRIGGER')
    OR (c.relname NOT IN ('constat_party_circumstances','constat_witnesses','constat_scan_links')
     AND has_table_privilege('axiora_app',c.oid,'DELETE')))) THEN
  RAISE EXCEPTION 'Excess runtime privileges';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'axiora' AND c.relname IN ('constat_revisions','constat_admin_decisions','workflow_events','api_idempotency')
   AND has_any_column_privilege('axiora_app',c.oid,'UPDATE')) THEN
  RAISE EXCEPTION 'Runtime can change immutable history';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_constraint con JOIN pg_namespace n ON n.oid = con.connamespace
  WHERE n.nspname = 'axiora' AND NOT con.convalidated) THEN
  RAISE EXCEPTION 'Unvalidated constraint';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'axiora' AND (NOT i.indisvalid OR NOT i.indisready)) THEN
  RAISE EXCEPTION 'Invalid index';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'axiora' AND t.tgenabled <> 'O') THEN
  RAISE EXCEPTION 'Disabled/nonstandard trigger';
 END IF;
 IF (SELECT count(*) FROM axiora.circumstances) <> 17 THEN RAISE EXCEPTION 'Expected 17 circumstances'; END IF;
END $$;
