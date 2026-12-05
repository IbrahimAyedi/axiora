SET LOCAL search_path = axiora, pg_catalog;

-- Registration may create only the identity columns. role remains server-owned.
GRANT INSERT (uid,email,email_normalized),
      SELECT (uid,email,email_normalized)
ON users TO axiora_auth;
