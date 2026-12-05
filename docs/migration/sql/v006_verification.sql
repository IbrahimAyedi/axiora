\set ON_ERROR_STOP on
BEGIN READ ONLY;
\ir guard.sql
\ir assert_v006.sql
SELECT current_database(), current_user, inet_server_addr(), inet_server_port();
SELECT has_column_privilege('axiora_auth','axiora.users','uid','INSERT') AS uid_insert,
 has_column_privilege('axiora_auth','axiora.users','email','INSERT') AS email_insert,
 has_column_privilege('axiora_auth','axiora.users','email_normalized','INSERT') AS normalized_insert,
 has_column_privilege('axiora_auth','axiora.users','role','INSERT') AS role_insert_must_be_false,
 has_column_privilege('axiora_auth','axiora.users','role','UPDATE') AS role_update_must_be_false,
 has_column_privilege('axiora_auth','axiora.users','uid','SELECT') AS uid_returning_select,
 has_column_privilege('axiora_auth','axiora.users','email','SELECT') AS email_returning_select,
 has_column_privilege('axiora_auth','axiora.users','email_normalized','SELECT') AS normalized_returning_select;
SELECT has_table_privilege('axiora_app','axiora.auth_credentials','SELECT') AS app_credentials_select_must_be_false,
 has_table_privilege('axiora_app','axiora.auth_credentials','INSERT') AS app_credentials_insert_must_be_false;
COMMIT;
