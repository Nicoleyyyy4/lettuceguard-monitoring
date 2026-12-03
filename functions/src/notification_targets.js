'use strict';

function partitionNotificationTargets(records) {
  const targets = { fids: [], tokens: [] };
  for (const record of records) {
    if (typeof record?.fid === 'string' && record.fid.length > 0) {
      targets.fids.push({
        uid: record.uid,
        key: record.key,
        target: record.fid,
      });
    } else if (typeof record?.token === 'string' && record.token.length > 0) {
      targets.tokens.push({
        uid: record.uid,
        key: record.key,
        target: record.token,
      });
    }
  }
  return targets;
}

function isInvalidInstallationError(code) {
  return [
    'messaging/invalid-registration-token',
    'messaging/registration-token-not-registered',
    'messaging/installation-id-not-registered',
  ].includes(code);
}

function chunkEntries(entries, size) {
  if (!Number.isInteger(size) || size < 1) {
    throw new RangeError('Chunk size must be a positive integer.');
  }
  const chunks = [];
  for (let i = 0; i < entries.length; i += size) {
    chunks.push(entries.slice(i, i + size));
  }
  return chunks;
}

module.exports = {
  chunkEntries,
  isInvalidInstallationError,
  partitionNotificationTargets,
};
