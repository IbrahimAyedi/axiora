# AXIORA Part 5 Firestore authorization tests

This directory contains local-only Firestore Rules tests for the current legacy
authoritative path:

`users/{ownerUid}/constats/{constatId}`

The suite uses the Firebase Emulator Suite with the fake project ID
`demo-axiora-rules`. It does not connect to an AXIORA Firebase project or modify
production data.

## Run locally

Java 21 is selected only for the current PowerShell process. The machine's
default Java and `JAVA_HOME` remain unchanged.

```powershell
cd firestore_rules_tests
$env:JAVA_HOME = $part4bJdk
$env:Path = "$part4bJdk\bin;$env:Path"
firebase emulators:exec --only firestore --project demo-axiora-rules --config firebase.part4b.json "npm --prefix firestore_rules_tests test"
```

Expected suite size: 126 cases (38 allowed and 88 denied).

## Enforced contracts

- Authentication helpers are explicit, and admin authorization requires an
  existing root user document with `role == 'admin'`. There is no
  `superAdmin` bypass.
- A normal account may create only its own non-privileged root profile. Client
  writes cannot set roles or insurance identity. Existing root identity and
  privileged fields cannot be changed by the owner. Client-side admin identity
  patches are denied; the trusted Functions backend owns reviewed changes.
- Party A owns draft creation and exact draft-field edits. Submission is the
  single `draft -> submitted` transition, preserves immutable identity, and
  requires a stable `clientRequestId`. Only drafts may be deleted.
- Assigned Party B may read a submitted master and make only the three known
  pending-state patches: driver snapshot, vehicle snapshot, and insurance
  snapshot/completion. Confirmation, correction request, and rejection each
  have a dedicated exact transition contract.
- Correction history is append-only. The appended entry must identify the
  assigned Party B and be the sole new item. Party A may patch only the known
  correction-data fields and may reconfirm only by resolving the active final
  correction entry without rewriting prior history.
- Accepted constats and final admin states are locked from all client writes.
  The trusted `adminDecision` callable owns master and mirror decisions.
- `approved_constats` is an admin-readable queue. Every client-side create,
  update, and delete is denied; trusted triggers and callables own mutations.
- Notification creation must match an existing authoritative master, actor,
  recipient, deterministic document ID, and transition-specific type. A user
  may read only their notifications and may change only `read` to `true`.
- Scan subcollections are readable only by their owner or an admin and are not
  client-writable because the current runtime save helper is unwired.
- Profile subcollections are owner/admin readable. Owner profile edits exclude
  identity and privileged insurance assignment; reviewed insurance identity
  changes are admin-only.
- `insurance_users` mappings are strictly readable by the mapped owner/admin
  and denied for every client write. Registration, uniqueness reservation, and
  reviewed changes are trusted-backend operations.
- A user may create/read only their own pending insurance-change request. An
  admin may list requests, but all client review writes are denied.

## Runtime audit and trusted-backend cutover

The application continues to write full draft snapshots with merge semantics
and submits inside a transaction. The following privileged operations are now
implemented by the Part 5 trusted Functions backend and deliberately denied to
all Flutter clients:

- registration and insurance-number uniqueness reservation;
- initial Party B assignment/handoff;
- accepted-mirror population and all mirror decisions;
- master admin decisions and their deterministic notifications;
- insurance-change approval/rejection, profile and mapping changes, and their
  deterministic notifications.

The suite includes explicit Part 5 cutover attacks proving that even an admin
client cannot recreate a mirror, mutate mapping metadata, review an insurance
request, or invoke any of the superseded direct-write paths.
