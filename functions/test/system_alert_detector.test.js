const test = require('node:test');
const assert = require('node:assert/strict');
const { applySystemReading, getConditions } = require('../src/system_alert_detector');

const now = Date.UTC(2026, 10, 23, 1);
function payload(overrides = {}) {
  return {
    timestamp: now,
    airTemperature: 22,
    waterTemperature: 20,
    airHumidity: 60,
    ph: 6,
    tds: 700,
    waterLevel: { percentage: 80 },
    sensorErrors: {},
    ...overrides,
  };
}

test('uses the existing pH, water-temperature, water-level and sensor-error conditions', () => {
  const active = getConditions(payload({
    waterTemperature: 23.5,
    ph: 5.2,
    waterLevel: { percentage: 20 },
    sensorErrors: { dht22Error: true, tdsError: true, adcSaturation: true },
  }));
  for (const key of ['dht22', 'tds_sensor', 'adc_saturation', 'ph_range', 'water_temperature', 'water_level']) {
    assert.equal(active.has(key), true, `${key} should be active`);
  }
  assert.equal(active.has('humidity_range'), false);
  assert.equal(active.has('tds_range'), false);
});

test('opens a single persistent event and resolves it after the configured safe condition', () => {
  let state = { lastReadingTime: null, active: {} };
  const warning = applySystemReading(state, payload({ ph: 5.1 }), 'node', now);
  state = warning.state;
  assert.equal(warning.changed.length, 1);
  const repeated = applySystemReading(state, payload({ ph: 5.1, timestamp: now + 3000 }), 'node', now + 3000);
  assert.equal(repeated.changed.length, 0);
  const recovered = applySystemReading(repeated.state, payload({ timestamp: now + 6000 }), 'node', now + 6000);
  assert.equal(recovered.changed[0].isResolved, true);
  assert.equal(recovered.changed[0].status, 'resolved');
});

test('stale and out-of-order system snapshots are ignored', () => {
  const stale = applySystemReading(null, payload({ timestamp: now - 31_000, waterLevel: { percentage: 1 } }), 'node', now);
  assert.equal(stale.changed.length, 0);
  const first = applySystemReading(null, payload({ waterLevel: { percentage: 1 } }), 'node', now);
  const old = applySystemReading(first.state, payload({ timestamp: now - 3000, waterLevel: { percentage: 1 } }), 'node', now);
  assert.equal(old.changed.length, 0);
});
