# AXIORA local backend foundation

This isolated Fastify service is the Task 5A foundation. It only targets the
local PostgreSQL instance `127.0.0.1:5432/DBAXIORA` and uses separate pools
for `axiora_app` and `axiora_auth`.

## PowerShell 5.1

From `backend`:

```powershell
npm install
Copy-Item .env.example .env
notepad .env
npm run build
npm test
npm start
```

Set `DB_APP_PASSWORD` and `DB_AUTH_PASSWORD` locally in `.env`. Do not commit
`.env` or print its contents. The service exposes:

- `GET http://127.0.0.1:3000/health`
- `GET http://127.0.0.1:3000/ready`

`/ready` performs read-only `SELECT 1` checks through both least-privilege
pools. It does not expose database details or connection errors.

## Local authentication

The local authentication endpoints use the `axiora_auth` pool only:

- `POST /auth/register` with `{ "email": "...", "password": "..." }`
- `POST /auth/login` with the same body
- `POST /auth/logout` with `Authorization: Bearer <token>`
- `GET /auth/me` with `Authorization: Bearer <token>`

Passwords are hashed with Argon2id. Registration inserts the user and
credential in one transaction on one authentication-pool client; the public
request cannot select a role. Valid registration requests receive HTTP 202
`{ "message": "Registration request received" }` for both new and existing
addresses, without user details or session creation. Login alone returns a
random session token; only its SHA-256 hash is stored, with seven-day expiry
and revocation. Failed logins use a dummy Argon2id verification when the
account is absent or ineligible. Request schemas reject extra fields and types.

Login and registration share limits of 10 attempts per TCP peer per minute,
30 total attempts per minute and two concurrent operations. All attempts,
including successes and invalid bodies, consume budget before password work.
Proxy headers are ignored. The in-memory peer map is capped at 256 entries
with expiry pruning and no eviction of active quotas. Limits reset on restart;
they are intended for this local single-instance backend.

For safe local verification, use a disposable/mock test environment first:

```powershell
npm run build
npm test
npm run verify:auth-sql
```

Do not create accounts in persistent `DBAXIORA` without explicit operator
approval. If approved, start the service with local `.env` credentials only,
then exercise `/health`, `/ready`, registration, login, `/auth/me`, and
logout with a local HTTP client. Never put passwords or bearer tokens in
PowerShell history, logs, source files, or chat.

`verify:auth-sql` captures the actual service queries using an in-memory client,
then plans them with PostgreSQL `EXPLAIN` **without ANALYZE**, under axiora_auth
in a READ ONLY transaction. It executes no INSERT/UPDATE. This checks binding,
types, planning and permissions, but cannot prove successful live registration.
See [TASK 5B.1-FIX](docs/TASK-5B1-FIX.md) for results and the approved-test gate.
