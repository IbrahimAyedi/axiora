-- Read-only assertions, also executed before the migration transaction commits.
DO $$
DECLARE
 t regclass;
 col text;
BEGIN
 IF (SELECT count(*) FROM axiora.schema_migrations) <> 7
 OR EXISTS (SELECT 1 FROM axiora.schema_migrations WHERE version NOT BETWEEN 1 AND 7) THEN
  RAISE EXCEPTION 'Expected exactly V001-V007 history';
 END IF;
 IF NOT has_table_privilege('axiora_app','axiora.users','SELECT')
 OR has_table_privilege('axiora_app','axiora.users','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
 OR has_any_column_privilege('axiora_app','axiora.users','INSERT,UPDATE,REFERENCES') THEN
  RAISE EXCEPTION 'Business users access must be SELECT only, including column grants';
 END IF;
 IF EXISTS (SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member
            WHERE r.rolname IN ('axiora_app','axiora_auth'))
 OR EXISTS (SELECT 1 FROM pg_class c CROSS JOIN LATERAL aclexplode(c.relacl) x
            WHERE c.oid = 'axiora.users'::regclass AND x.grantee = 0)
 OR EXISTS (SELECT 1 FROM pg_attribute a CROSS JOIN LATERAL aclexplode(a.attacl) x
            WHERE a.attrelid = 'axiora.users'::regclass AND x.grantee = 0) THEN
  RAISE EXCEPTION 'Unexpected runtime membership or PUBLIC users grant';
 END IF;
 -- Test all secret tables at BOTH table and column level, including grant options.
 FOREACH t IN ARRAY ARRAY['axiora.auth_credentials'::regclass,'axiora.auth_sessions'::regclass,
   'axiora.auth_action_tokens'::regclass,'axiora.admin_mfa_factors'::regclass,
   'axiora.admin_mfa_recovery_codes'::regclass] LOOP
  IF has_table_privilege('axiora_app',t,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
  OR has_any_column_privilege('axiora_app',t,'SELECT,INSERT,UPDATE,REFERENCES') THEN
   RAISE EXCEPTION 'Business runtime can access an authentication/MFA table';
  END IF;
 END LOOP;
 -- V006 registration + all users columns consumed by login/me remain accessible.
 FOREACH col IN ARRAY ARRAY['uid','email','email_normalized','email_verified_at','role','account_status','auth_version'] LOOP
  IF NOT has_column_privilege('axiora_auth','axiora.users',col,'SELECT') THEN
   RAISE EXCEPTION 'Missing users authentication SELECT';
  END IF;
 END LOOP;
 IF NOT has_column_privilege('axiora_auth','axiora.users','auth_version','UPDATE')
 OR has_column_privilege('axiora_auth','axiora.users','account_status','UPDATE')
 OR has_any_column_privilege('axiora_app','axiora.schema_migrations','SELECT,INSERT,UPDATE,REFERENCES')
 OR EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'axiora'::regnamespace
            AND (p.prosecdef OR has_function_privilege('axiora_app',p.oid,'EXECUTE'))) THEN
  RAISE EXCEPTION 'Unsafe authentication boundary or migration ledger access';
 END IF;
END $$;

