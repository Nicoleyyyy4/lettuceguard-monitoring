'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {
  chunkEntries,
  isInvalidInstallationError,
  partitionNotificationTargets,
} = require('../src/notification_targets');

test('routes Firebase Installation IDs and legacy registration tokens separately', () => {
  const targets = partitionNotificationTargets([
    { uid: 'new-user', key: 'fid-key', fid: 'fid-value' },
    { uid: 'old-user', key: 'token-key', token: 'token-value' },
    { uid: 'empty-user', key: 'empty-key', fid: '' },
    { uid: 'both-user', key: 'both-key', fid: 'preferred-fid', token: 'legacy-token' },
  ]);

  assert.deepEqual(targets, {
    fids: [{ uid: 'new-user', key: 'fid-key', target: 'fid-value' },
      { uid: 'both-user', key: 'both-key', target: 'preferred-fid' }],
    tokens: [{ uid: 'old-user', key: 'token-key', target: 'token-value' }],
  });
});

test('identifies invalid legacy tokens and FIDs for per-record cleanup', () => {
  assert.equal(isInvalidInstallationError('messaging/invalid-registration-token'), true);
  assert.equal(isInvalidInstallationError('messaging/registration-token-not-registered'), true);
  assert.equal(isInvalidInstallationError('messaging/installation-id-not-registered'), true);
  assert.equal(isInvalidInstallationError('messaging/server-unavailable'), false);
});

test('chunks notification recipients at the Admin SDK limit without reordering', () => {
  const entries = Array.from({ length: 1001 }, (_, id) => id);
  const chunks = chunkEntries(entries, 500);
  assert.deepEqual(chunks.map((chunk) => chunk.length), [500, 500, 1]);
  assert.deepEqual(chunks.flat(), entries);
  assert.throws(() => chunkEntries(entries, 0), RangeError);
});
