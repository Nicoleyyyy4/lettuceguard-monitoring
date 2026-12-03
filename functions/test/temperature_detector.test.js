const test = require('node:test');
const assert = require('node:assert/strict');
const { applyTemperatureAction, applyTemperatureReading, emptyState } = require('../src/temperature_detector');

const now = Date.UTC(2026, 10, 23, 1);
function reading(timestamp, airTemperature, sensorErrors = {}) {
  return { timestamp, airTemperature, sensorErrors };
}

test('air temperature requires three distinct fresh readings above its threshold', () => {
  let state = emptyState();
  for (let i = 0; i < 2; i++) {
    state = applyTemperatureReading(state, reading(now + i * 3000, 28), 'node', now + i * 3000).state;
    assert.equal(state.latestEvent, null);
  }
  const confirmed = applyTemperatureReading(state, reading(now + 6000, 28), 'node', now + 6000);
  assert.equal(confirmed.state.latestEvent.temperatureLevel, 'high');
  assert.equal(confirmed.notification.revision, 1);
});

test('repeated and out-of-order samples do not count twice', () => {
  let state = emptyState();
  state = applyTemperatureReading(state, reading(now, 32), 'node', now).state;
  const repeated = applyTemperatureReading(state, reading(now, 32), 'node', now);
  assert.equal(repeated.state.criticalCount, 1);
  assert.equal(repeated.notification, null);
  const old = applyTemperatureReading(repeated.state, reading(now - 3000, 32), 'node', now);
  assert.equal(old.state.lastReadingTime, now);
});

test('extreme temperature opens immediately and lower readings recover with hysteresis confirmations', () => {
  let state = applyTemperatureReading(emptyState(), reading(now, 35), 'node', now).state;
  assert.equal(state.latestEvent.temperatureLevel, 'extreme');
  assert.equal(state.latestEvent.isResolved, false);
  for (let i = 1; i <= 3; i++) {
    state = applyTemperatureReading(state, reading(now + i * 3000, 24), 'node', now + i * 3000).state;
  }
  assert.equal(state.latestEvent.temperatureLevel, 'normal');
  assert.equal(state.latestEvent.isResolved, true);
});

test('stale, invalid, and sensor-error data never creates an alert', () => {
  for (const payload of [
    reading(now - 31_000, 36),
    reading(now, 36, { dht22Error: true }),
    { timestamp: now, sensorErrors: {} },
    reading(now + 10_000, 36),
  ]) {
    const result = applyTemperatureReading(emptyState(), payload, 'node', now);
    assert.equal(result.state.latestEvent, null);
    assert.equal(result.notification, null);
  }
});

test('acknowledgment preserves an active abnormal state and presentation is idempotent', () => {
  const started = applyTemperatureReading(emptyState(), reading(now, 36), 'node', now);
  const id = started.state.latestEvent.id;
  const acknowledged = applyTemperatureAction(started.state, id, 'acknowledge', 4, now + 1);
  assert.equal(acknowledged.event.isAcknowledged, true);
  assert.equal(acknowledged.event.isResolved, false);
  const repeated = applyTemperatureAction(acknowledged.state, id, 'acknowledge', 4, now + 2);
  assert.equal(repeated.changed, false);
  const presented = applyTemperatureAction(acknowledged.state, id, 'presented', 4, now + 3);
  assert.equal(presented.event.presentedPriority, 4);
});
