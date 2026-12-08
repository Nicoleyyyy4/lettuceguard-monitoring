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
  for (const key of ['dht22', 'tds_sensor', 'adc_saturation', 'water_temperature', 'water_level']) {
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

test('humidity and TDS use configured ranges, deduplicate, recover and reopen', () => {
  let result = applySystemReading(null, payload({ airHumidity: 40, tds: 900 }), 'node', now);
  assert.deepEqual(result.notifications.map((event) => event.alertType).sort(), ['air_humidity', 'tds_range']);
  assert.ok(result.notifications.every((event) => event.message && event.severity === 'warning'));
  const firstIds = result.notifications.map((event) => event.id);
  result = applySystemReading(result.state, payload({ airHumidity: 40, tds: 900, timestamp: now + 3000 }), 'node', now + 3000);
  assert.equal(result.notifications.length, 0);
  result = applySystemReading(result.state, payload({ timestamp: now + 6000 }), 'node', now + 6000);
  assert.equal(result.changed.filter((event) => event.isResolved).length, 2);
  result = applySystemReading(result.state, payload({ airHumidity: 40, tds: 900, timestamp: now + 9000 }), 'node', now + 9000);
  assert.equal(result.notifications.length, 2);
  assert.ok(result.notifications.every((event) => !firstIds.includes(event.id)));
});

test('missing, implausible and faulty parameters never start or resolve range incidents', () => {
  const bad = payload({ airHumidity: null, ph: null, tds: null, waterTemperature: null, waterLevel: null });
  assert.equal(applySystemReading(null, bad, 'node', now).notifications.length, 0);
  let result = applySystemReading(null, payload({ airHumidity: 40, tds: 900, ph: 5 }), 'node', now);
  result = applySystemReading(result.state, { ...bad, timestamp: now + 3000 }, 'node', now + 3000);
  assert.equal(result.changed.length, 0);
  result = applySystemReading(result.state, payload({ timestamp: now + 6000,
    sensorErrors: { dht22Error: true, tdsError: true, phError: true } }), 'node', now + 6000);
  assert.equal(result.state.active.air_humidity.isResolved, false);
  assert.equal(result.state.active.tds_range.isResolved, false);
  assert.equal(result.state.active.ph_range.isResolved, false);
  const implausible = payload({ airHumidity: 101, tds: -1, ph: 15, waterTemperature: -127,
    waterLevel: { percentage: -1 } });
  assert.equal(applySystemReading(null, implausible, 'node', now).notifications.length, 0);
});

test('water warning escalates only at 23 and re-arms acknowledgment on escalation', () => {
  let result = applySystemReading(null, payload({ waterTemperature: 22.5 }), 'node', now);
  result.state.active.water_temperature.isAcknowledged = true;
  result = applySystemReading(result.state, payload({ waterTemperature: 22.6, timestamp: now + 3000 }), 'node', now + 3000);
  assert.equal(result.notifications.length, 0);
  result = applySystemReading(result.state, payload({ waterTemperature: 23, timestamp: now + 6000 }), 'node', now + 6000);
  assert.equal(result.notifications[0].severity, 'critical');
  assert.equal(result.notifications[0].isAcknowledged, false);
  result = applySystemReading(result.state, payload({ waterTemperature: 22, timestamp: now + 9000 }), 'node', now + 9000);
  assert.equal(result.state.active.water_temperature.isResolved, true);
});
