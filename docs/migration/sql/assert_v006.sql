-- Assertions for the forward-only registration ACL; safe in a READ ONLY transaction.
DO $$
DECLARE
 default_expr text;
 role_constraint text;
BEGIN
 SELECT pg_get_expr(ad.adbin, ad.adrelid)
 INTO default_expr
 FROM pg_attrdef ad
 JOIN pg_class c ON c.oid = ad.adrelid
 JOIN pg_namespace n ON n.oid = c.relnamespace
 JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = ad.adnum
 WHERE n.nspname = 'axiora' AND c.relname = 'users' AND a.attname = 'role';

 IF default_expr IS DISTINCT FROM '''user''::text' THEN
  RAISE EXCEPTION 'users.role must default to user';
 END IF;

 SELECT pg_get_constraintdef(con.oid)
 INTO role_constraint
 FROM pg_constraint con
 JOIN pg_class c ON c.oid = con.conrelid
 JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'axiora' AND c.relname = 'users'
   AND con.contype = 'c' AND pg_get_constraintdef(con.oid) LIKE '%role%';

 IF role_constraint IS NULL OR role_constraint NOT LIKE '%''user''%'
 OR role_constraint NOT LIKE '%''admin''%' THEN
  RAISE EXCEPTION 'users.role constraint must remain user/admin';
 END IF;

 IF NOT has_schema_privilege('axiora_auth','axiora','USAGE')
 OR NOT has_column_privilege('axiora_auth','axiora.users','uid','INSERT')
 OR NOT has_column_privilege('axiora_auth','axiora.users','email','INSERT')
 OR NOT has_column_privilege('axiora_auth','axiora.users','email_normalized','INSERT')
 OR NOT has_column_privilege('axiora_auth','axiora.users','uid','SELECT')
 OR NOT has_column_privilege('axiora_auth','axiora.users','email','SELECT')
 OR NOT has_column_privilege('axiora_auth','axiora.users','email_normalized','SELECT') THEN
  RAISE EXCEPTION 'Missing minimal registration ACL';
 END IF;

 IF has_column_privilege('axiora_auth','axiora.users','role','INSERT')
 OR has_column_privilege('axiora_auth','axiora.users','role','UPDATE')
 OR has_column_privilege('axiora_auth','axiora.users','account_status','INSERT')
 OR has_column_privilege('axiora_auth','axiora.users','auth_version','INSERT')
 OR has_table_privilege('axiora_auth','axiora.users','DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
  RAISE EXCEPTION 'Authentication runtime can escalate or broadly alter users';
 END IF;

 IF has_table_privilege('axiora_app','axiora.auth_credentials','SELECT')
 OR has_table_privilege('axiora_app','axiora.auth_credentials','INSERT')
 OR has_table_privilege('axiora_app','axiora.auth_credentials','UPDATE')
 OR has_table_privilege('axiora_app','axiora.auth_credentials','DELETE') THEN
  RAISE EXCEPTION 'Business runtime must remain isolated from credentials';
 END IF;
END $$;
