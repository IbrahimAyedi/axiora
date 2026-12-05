"""Offline emulator checkpoint validation. No network, credentials or live writes."""
from pathlib import Path
import base64, hashlib, json, struct, sys
def read_json(p):
    return json.loads(p.read_text(encoding='utf-8-sig'))
def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()
def crc32c(data):
    crc = 0xffffffff
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ (0x82f63b78 if crc & 1 else 0)
    return crc ^ 0xffffffff
def records(p):
    data = p.read_bytes(); offset = 0; result = []; partial = bytearray()
    while offset < len(data):
        remaining = 32768 - offset % 32768
        if remaining < 7:
            assert not any(data[offset:offset+remaining]), 'Invalid record padding'
            offset += remaining
            continue
        assert offset + 7 <= len(data), 'Truncated record header'
        checksum, size, kind = struct.unpack_from('<IHB', data, offset)
        offset += 7
        assert size <= remaining - 7 and offset + size <= len(data), 'Truncated record body'
        chunk = data[offset:offset+size]; offset += size
        computed = crc32c(bytes([kind]) + chunk)
        masked = (((computed >> 15) | (computed << 17)) + 0xa282ead8) & 0xffffffff
        assert checksum == masked, 'Record CRC32C mismatch'
        if kind == 1:
            assert not partial
            result.append(chunk)
        elif kind == 2:
            assert not partial
            partial.extend(chunk)
        elif kind == 3:
            assert partial
            partial.extend(chunk)
        elif kind == 4:
            assert partial
            partial.extend(chunk); result.append(bytes(partial)); partial.clear()
        else:
            raise AssertionError('Unknown record type')
    assert not partial, 'Incomplete multi-part record'
    return result
def varint(data, pos):
    value = shift = 0
    while True:
        assert pos < len(data) and shift < 70
        b = data[pos]; pos += 1; value |= (b & 127) << shift
        if not b & 128:
            return value, pos
        shift += 7
def protobuf(data, pos=0, group=None):
    fields = []
    while pos < len(data):
        tag, pos = varint(data, pos); number, wire = tag >> 3, tag & 7
        assert number > 0
        if wire == 4:
            assert number == group
            return fields, pos
        if wire == 0:
            value, pos = varint(data, pos)
        elif wire == 2:
            size, pos = varint(data, pos); assert pos+size <= len(data)
            value = data[pos:pos+size]; pos += size
        elif wire == 3:
            value, pos = protobuf(data, pos, number)
        elif wire in (1,5):
            size = 8 if wire == 1 else 4; assert pos+size <= len(data)
            value = data[pos:pos+size]; pos += size
        else:
            raise AssertionError('Invalid protobuf wire type')
        fields.append((number,wire,value))
    assert group is None, 'Unterminated protobuf group'
    return fields,pos
def one(fields, number):
    matches = [v for n,w,v in fields if n == number]
    assert len(matches) == 1, f'Expected one field {number}'
    return matches[0]


def verify(export):
    assert not export.is_symlink(), 'Unsafe export root'
    export = export.resolve()
    assert export.is_dir() and not any(p.is_symlink() for p in export.rglob('*')), 'Unsafe export'
    metadata = read_json(export / 'firebase-export-metadata.json')
    for name in ('auth', 'firestore', 'storage'):
        destination = (export / metadata[name]['path']).resolve()
        destination.relative_to(export)
        assert destination.is_dir(), 'Missing component data'
    accounts = read_json(export / metadata['auth']['path'] / 'accounts.json')['users']
    assert len({a['localId'] for a in accounts}) == len(accounts)
    expected = {'qa-admin@axiora.test': 'admin', 'qa-driver@axiora.test': 'user'}
    identities = {}
    for email, role in expected.items():
        matches = [a for a in accounts if a.get('email', '').lower() == email]
        assert len(matches) == 1, 'Missing/duplicate demo identity'
        account = matches[0]
        assert account.get('emailVerified') and not account.get('disabled') and account.get('passwordHash'), 'Unusable demo identity'
        identities[account['localId']] = (email, role)
    assert isinstance(read_json(export / metadata['auth']['path'] / 'config.json'), dict)
    overall_path = (export / metadata['firestore']['metadata_file']).resolve()
    overall_path.relative_to(export)
    overall = records(overall_path)
    assert overall[0] == b'3' and len(overall) > 1
    assert all(protobuf(r)[1] == len(r) for r in overall[1:])
    data_files = list((export / metadata['firestore']['path']).rglob('output-*'))
    assert data_files
    documents = {}
    for data_file in data_files:
        for entity in records(data_file):
            fields, consumed = protobuf(entity)
            assert consumed == len(entity)
            reference, _ = protobuf(one(fields, 13))
            assert one(reference, 13).decode() in ('demo-axiora-01', 'dev~demo-axiora-01'), 'Non-QA Firestore project'
            key, _ = protobuf(one(reference, 14))
            parts = []
            for n, w, element in key:
                if n == 1:
                    parts.extend([one(element, 2).decode(), one(element, 4).decode()])
            document_path = '/'.join(parts)
            assert document_path not in documents
            properties = {}
            for n, w, value in fields:
                if n in (14, 15):
                    prop, _ = protobuf(value)
                    properties[one(prop, 3).decode()] = protobuf(one(prop, 5))[0]
            documents[document_path] = properties
    for uid, (email, role) in identities.items():
        profile = documents['users/' + uid]
        assert one(profile['role'], 3).decode() == role, 'Incorrect authoritative role'
        assert one(profile['email'], 3).decode() == email
    storage = export / metadata['storage']['path']
    buckets = read_json(storage / 'buckets.json')
    assert buckets
    blobs = list((storage / 'blobs').glob('*'))
    objects = list((storage / 'metadata').glob('*.json'))
    assert len(blobs) == len(objects)
    for obj_file in objects:
        obj = read_json(obj_file)
        assert obj['bucket'] == 'demo-axiora-01.appspot.com', 'Non-QA storage bucket'
        raw = (storage / 'blobs' / obj_file.stem).read_bytes()
        assert len(raw) == int(obj['size'])
        assert base64.b64encode(hashlib.md5(raw).digest()).decode() == obj['md5Hash']
        assert crc32c(raw) == int(obj['crc32c'])
    files = {str(p.relative_to(export)).replace('\\', '/'): digest(p) for p in sorted(export.rglob('*')) if p.is_file()}
    return {'status': 'VERIFIED', 'project': 'demo-axiora-01', 'authUsers': len(accounts),
            'firestoreDocuments': len(documents), 'storageObjects': len(objects),
            'bothDemoAccountsIncluded': True, 'authoritativeRoles': 'PASS',
            'recordCrc32cAndProtobuf': 'PASS', 'storageIntegrity': 'PASS', 'files': files,
            'limitation': 'Offline validation; no emulator restart or real restore performed.'}

if __name__ == '__main__':
    export = Path(sys.argv[1]).resolve()
    manifest = Path(sys.argv[2]).resolve()
    assert export not in manifest.parents, 'Manifest must be outside immutable export'
    report = verify(export)
    with manifest.open('x', encoding='utf-8') as output:
        json.dump(report, output, indent=2)
    print(json.dumps({k: v for k, v in report.items() if k != 'files'}))
