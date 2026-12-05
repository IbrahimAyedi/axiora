import {after, before, beforeEach, test} from 'node:test';
import {readFile} from 'node:fs/promises';
import {assertFails, assertSucceeds, initializeTestEnvironment} from '@firebase/rules-unit-testing';
import {getBytes, ref, uploadBytes} from 'firebase/storage';

let environment;
before(async () => {
  environment = await initializeTestEnvironment({
    projectId: 'demo-axiora-01',
    storage: {
      host: '127.0.0.1', port: 9199,
      rules: await readFile(new URL('../../storage.rules', import.meta.url), 'utf8'),
    },
  });
});
beforeEach(() => environment.clearStorage());
after(() => environment?.cleanup());
const image = new Uint8Array([137, 80, 78, 71]);
const object = (uid, path = 'users/owner/photo.png') =>
  ref((uid ? environment.authenticatedContext(uid) : environment.unauthenticatedContext()).storage(), path);

test('Storage: owner can upload and read an image', async () => {
  const target = object('owner');
  await assertSucceeds(uploadBytes(target, image, {contentType: 'image/png'}));
  await assertSucceeds(getBytes(target));
});
test('Storage: unauthenticated upload is denied', () =>
  assertFails(uploadBytes(object(null), image, {contentType: 'image/png'})));
test('Storage: another user cannot upload to the owner path', () =>
  assertFails(uploadBytes(object('outsider'), image, {contentType: 'image/png'})));
test('Storage: another user cannot read the owner image', async () => {
  await uploadBytes(object('owner'), image, {contentType: 'image/png'});
  await assertFails(getBytes(object('outsider')));
});
test('Storage: non-image and non-PDF content is denied', () =>
  assertFails(uploadBytes(object('owner'), image, {contentType: 'application/javascript'})));
test('Storage: owner can upload a PDF', () =>
  assertSucceeds(uploadBytes(object('owner', 'users/owner/document.pdf'), image, {contentType: 'application/pdf'})));
test('Storage: oversized image is denied', () =>
  assertFails(uploadBytes(object('owner'), new Uint8Array(10 * 1024 * 1024 + 1), {contentType: 'image/png'})));
test('Storage: direct access to trusted evidence paths is denied', () =>
  assertFails(uploadBytes(object('owner', 'constat_evidence/v1/owner/constat/photo.png'), image, {contentType: 'image/png'})));
