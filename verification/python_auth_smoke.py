"""Local Auth emulator smoke using the actual Python Firebase Admin verifier.

Invoked by python_auth_smoke.cjs. No credential files, protected images, fake
verifier hook, OCR processing or deployment. YOLO classes load existing weights.
"""
import json
import os
from pathlib import Path
import sys
import tempfile

assert os.environ.get('FIREBASE_AUTH_EMULATOR_HOST') == '127.0.0.1:9099'
assert os.environ.get('GCLOUD_PROJECT') == 'demo-axiora-01'
assert not os.environ.get('AXIORA_AUTH_TEST_MODE')
assert not os.environ.get('GOOGLE_APPLICATION_CREDENTIALS')
assert not os.environ.get('AXIORA_FIREBASE_CREDENTIALS')

root = Path(__file__).resolve().parents[2]
service = sys.argv[1]
assert service in ('ocr', 'yolo')
storage = tempfile.TemporaryDirectory(prefix='axiora-auth-smoke-')
os.environ['API_STORAGE_DIR'] = storage.name

if service == 'ocr':
    sys.path.insert(0, str(root / 'document_ai'))
    from app import app
    path = '/api/documents/extract'
else:
    sys.path.insert(0, str(root / 'damage_ai'))
    sys.path.insert(0, str(root / 'damage_ai/api'))
    from app import create_app
    app = create_app()
    path = '/api/predict'

# test_client supplies WSGI requests; authentication remains production code.
assert not app.config['TESTING']
client = app.test_client()
checks = []
missing_image_code = 'IMAGE_REQUIRED' if service == 'ocr' else 'MISSING_IMAGE'
for token_name, status, code in [
    (None, 401, 'MISSING_TOKEN'),
    ('AXIORA_SMOKE_VERIFIED_TOKEN', 400, missing_image_code),
    ('AXIORA_SMOKE_UNVERIFIED_TOKEN', 403, 'EMAIL_NOT_VERIFIED'),
]:
    headers = {} if token_name is None else {'Authorization': 'Bearer ' + os.environ[token_name]}
    response = client.post(path, headers=headers)
    body = response.get_json()
    # Damage service uses MISSING_IMAGE too; no uploaded bytes reach inference.
    assert response.status_code == status, (service, response.status_code, body.get('code'))
    assert body['code'] == code, (service, body.get('code'))
    checks.append(code)

response = client.post(path, headers={'Authorization': 'Bearer invalid-synthetic-token'})
assert response.status_code == 401, response.status_code
checks.append('INVALID_TOKEN')

if service == 'yolo':
    response = client.get('/api/classes', headers={
        'Authorization': 'Bearer ' + os.environ['AXIORA_SMOKE_VERIFIED_TOKEN']})
    assert response.status_code == 200, response.status_code
    classes = response.get_json()['classes']
    assert set(classes.values()) == {'dent', 'scratch', 'crack', 'glass_shatter', 'lamp_broken', 'tire_flat'}
    checks.append('PRODUCTION_CLASSES')

print(json.dumps({'service': service, 'checks': checks, 'result': 'PASS',
                  'scope': 'real SDK against local Auth emulator, not staging credentials'}))
storage.cleanup()
