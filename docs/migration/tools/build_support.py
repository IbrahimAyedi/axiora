"""Verify frozen migration bytes and manifest offline. Never regenerate applied SQL.
The former V005 generator is retired now that V001-V006 are installed.
Add new forward migrations explicitly, then update only their manifest entries.
"""
from pathlib import Path
import hashlib
import json

ROOT = Path(__file__).resolve().parents[1]
SQL = ROOT / 'sql'
FROZEN = [{'version': 1, 'filename': 'V001__identity_profiles.sql', 'sha256': '85818472676522779d2cb5ce1050cfb52fb30f444407e98bf8dee586b918d6da'}, {'version': 2, 'filename': 'V002__constats_forms_evidence.sql', 'sha256': '094e3ec1a7428af389cea964cdc7d84f2a4588e1ae64ca393b2a9899b35bad54'}, {'version': 3, 'filename': 'V003__auth_audit_delivery.sql', 'sha256': '2a633a49908b3aa8c7817e3ed1a400e54fdb433d47767cef21cf7ebb8650130b'}, {'version': 4, 'filename': 'V004__invariants_permissions.sql', 'sha256': '1c1caeb1739507a17073e6dfdea063ffe27ed1d6525f943246aa5174808b7222'}, {'version': 5, 'filename': 'V005__reference_indexes_triggers.sql', 'sha256': 'fc2eca2f21b4bebb66ab1b3a4789b98065df984095146e3fc43a17cb26119f4f'}, {'version': 6, 'filename': 'V006__auth_registration_acl.sql', 'sha256': 'ed5a2e5b450bef98dcf5e239ab1c8db9f2f4969efc7ec816940ca00cbd96f474'}]
manifest = json.loads((SQL / 'manifest.json').read_text(encoding='utf-8'))
if manifest[:6] != FROZEN:
    raise SystemExit('Frozen V001-V006 manifest entries changed; stop without rewriting anything.')
if [entry['version'] for entry in manifest] != list(range(1, 8)):
    raise SystemExit('Expected exactly V001-V007.')
for entry in manifest:
    if Path(entry['filename']).name != entry['filename']:
        raise SystemExit('Unsafe manifest filename.')
    digest = hashlib.sha256((SQL / entry['filename']).read_bytes()).hexdigest()
    if digest != entry['sha256']:
        raise SystemExit('Checksum mismatch: ' + entry['filename'])
print('PASS: 7 manifest hashes; frozen V001-V006 unchanged. Offline verification only; no files rewritten.')
