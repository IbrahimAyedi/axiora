# Safe AXIORA QA launcher

From the workspace root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\RUN_AXIORA_PFA.ps1 -DeviceId emulator-5554 -AvdName Pixel_5
```

This entry point is QA-only (`demo-axiora-01`). Production startup is separate;
this launcher has no real/production mode. It never calls pfa_seed.cjs,
provision_initial_accounts.cjs, Stop-PfaRun or Clear-PfaStalePorts.

Healthy Firebase, OCR, Damage, Angular and a verified running Android QA APK are
reused. An unhealthy, ambiguous or wrongly configured process blocks startup;
it is never stopped automatically. Only missing services are started. Newly
started workers alone are recorded for ownership; reused services are not adopted.
Do not use STOP as a persistence mechanism: emulator data lives in memory.

`-CheckOnly` checks current readiness without starting services, writing runtime
state or provisioning identities. `-SkipMobile` excludes Android. CheckOnly and
normal startup return exit 1 on a blocker, including missing original accounts.

## Cold Firebase startup

Empty startup is forbidden, including through tool/start_qa_emulators.ps1.
The workspace `.axiora-qa-restore.json` selects the verified checkpoint. Normal
launch needs no export parameters and restores that checkpoint only when Firebase
is absent. Its manifest SHA256 is pinned; missing/tampered data fails closed.
Explicit parameters must match the pinned selection; obsolete snapshots are refused.
Without a selection, both parameters are required when Firebase is absent:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\RUN_AXIORA_PFA.ps1 -ImportPath 'D:\path\qa-export' -ExportManifest 'D:\path\verified-manifest.json' -DeviceId emulator-5554
```

A manifest must contain project `demo-axiora-01`, status `VERIFIED` and a complete
`files` object mapping relative filenames to SHA256 hashes. Existing verified
reports with `newExportInventory` are supported. All files must match; extra
files, missing Auth/Firestore/Storage sections, links and escaping paths fail.
An import also requires the original demo emails in Auth. No manifest or export
is generated or overwritten by startup. The explicit export selects the point
in time restored; changes newer than it cannot be recovered from that export.
Before an intentional stop, arrange a separate, explicitly authorized export to
a new destination and verify it. Startup does not promise crash persistence.

An active full suite is reused; a supplied export is verified but never imported.
Any partial suite/occupied Firebase port blocks a cold start. The helper repeats
these guards immediately before the CLI call and never requests export-on-exit.
Java 21 is selected only for the helper process and its children.

## Readiness and safety

Checks cover all four emulator endpoints, six callable auth guards and both
registered Firestore triggers. AI runtime project/host variables and absence of
explicit Firebase credentials are checked through the installed Damage venv's
psutil. Missing psutil blocks reuse rather than skipping inspection. AI .env
files with explicit Firebase credentials are refused for newly started workers.
Angular must be the workspace development server with its QA configuration.

A running Android app is reused only with matching device/package and installed APK
SHA256 evidence from a QA worker. The previously verified startup evidence is
also accepted for compatibility. Unknown running APKs are left untouched and
require an explicitly approved rebuild. New installs use adb install -r, never
uninstall, pm clear or draft deletion. Mobile .env bytes are restored after build.

Original demo readiness requires both qa-admin@axiora.test (admin) and
qa-driver@axiora.test (user), enabled, email-verified, with matching Firestore
roles. The check only lists accounts/reads profiles; it never signs in, creates
accounts, changes passwords or submits a constat. Existence is not a password
login test. Missing identities fail readiness without automatic repair.

The selected checkpoint `recovery-artifacts/qa-demo-identities-20261106-162548-c61551f6/qa-export`
contains five QA accounts, ten Firestore documents and one Storage object,
including both restored demo emails and their authoritative roles. The three
synthetic accounts and their existing documents/insurance mapping remain intact.
The restored emails have new local UIDs; no legacy draft ownership or insurance
association was reassigned. Older verified exports remain untouched.

## Explicit checkpoint after QA changes

Emulator memory is volatile. Before a planned shutdown, pause manual QA writes
and complete pending requests, then create a NEW checkpoint from the workspace:

```powershell
$version = 'qa-checkpoint-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8)
powershell -NoProfile -ExecutionPolicy Bypass -File .\smart_constat\tool\pfa_checkpoint.ps1 -CheckpointDirectory (Join-Path .\recovery-artifacts $version)
```

This explicit helper verifies local QA routing/accounts, refuses an existing
destination, exports Auth/Firestore/Storage through the loopback hub, checks
record CRC32C, protobuf project IDs, demo profile roles, Storage checksums and
all file SHA256 hashes, then atomically advances the restore selection. A failed
export/verification leaves the previous selection intact. It never imports,
stops services, seeds accounts or changes production. Normal startup never calls it.
Do not resume writes until it finishes; export across emulators is not a single
transaction. Keep the new directory and `.axiora-qa-restore.json` together.

To explicitly select an already verified checkpoint, the same helper supports
`-SelectVerified`; this is a deliberate operator selection, including any rollback.
The ordinary launcher refuses a different export rather than silently falling back.
Protect exports as credential-bearing QA data: Auth contains password verifiers,
never include plaintext credentials in scripts, manifests, logs or reports.
No automatic checkpoint runs on exit. Changes after the last verified checkpoint
can be lost on a crash; repeat this procedure after future QA data changes.

Diagnostics are printed with the blocking component; worker logs are in logs/pfa.
No production rules, business logic, TOTP, verified exports or historical backup
are changed by this launcher. No authenticated document upload is part of startup.

Focused tests (no live service operations):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\smart_constat\tool\pfa_qa_tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\smart_constat\tool\pfa_safety_tests.ps1
```
