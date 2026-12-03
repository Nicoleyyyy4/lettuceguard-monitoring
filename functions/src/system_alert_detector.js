const { CONFIG } = require('./temperature_detector');

const issueDefinitions = {
  dht22: { title: 'DHT22 Sensor Error', sensorSource: 'DHT22', severity: 'error', message: 'Air Temperature & Humidity sensor failed to read or disconnected.' },
  ds18b20: { title: 'DS18B20 Sensor Error', sensorSource: 'DS18B20', severity: 'error', message: 'Water Temperature probe disconnected or returned an invalid measurement.' },
  ph_sensor: { title: 'pH Sensor Warning', sensorSource: 'pH Sensor', severity: 'error' },
  tds_sensor: { title: 'TDS / EC Sensor Error', sensorSource: 'TDS / EC Meter', severity: 'error', message: 'TDS sensor measurement is unavailable or invalid.' },
  ultrasonic: { title: 'HC-SR04 Level Sensor Error', sensorSource: 'HC-SR04', severity: 'error', message: 'Ultrasonic sensor pulse timeout or reservoir distance out of bounds.' },
  adc_saturation: { title: 'ADC Saturation Alert', sensorSource: 'ESP32 ADC', severity: 'warning', message: 'ESP32 analog input saturated. Check the analog sensor connections.' },
  ph_range: { title: 'pH Out of Optimal Range', sensorSource: 'pH Level', severity: 'warning' },
  water_temperature: { title: 'WATER TEMPERATURE HIGH', sensorSource: 'DS18B20', severity: 'critical' },
  water_level: { title: 'Low Water Level', sensorSource: 'Water Level', severity: 'warning' },
};

function finite(value) {
  const number = Number(value);
  return Number.isFinite(number) ? number : null;
}

function getConditions(payload) {
  const errors = payload.sensorErrors ?? {};
  const temp = finite(payload.waterTemperature);
  const ph = finite(payload.ph);
  let waterPct = finite(payload.waterLevelPct);
  if (payload.waterLevel && typeof payload.waterLevel === 'object') {
    waterPct = finite(payload.waterLevel.percentage);
  }
  const active = new Map();
  if (errors.dht22Error === true) active.set('dht22', 'DHT22 Sensor Error');
  if (errors.ds18b20Error === true) active.set('ds18b20', 'DS18B20 Sensor Error');
  if (errors.phError === true || errors.phUncalibrated === true) {
    active.set('ph_sensor', errors.phUncalibrated === true ? 'pH Sensor Warning' : 'pH Sensor Warning');
  } else if (ph !== null && (ph < 5.5 || ph > 6.5)) {
    active.set('ph_range', `pH ${ph.toFixed(2)} is outside the configured 5.5–6.5 range.`);
  }
  if (errors.ultrasonicError === true) active.set('ultrasonic', 'HC-SR04 Level Sensor Error');
  if (errors.tdsError === true) active.set('tds_sensor', 'TDS / EC Sensor Error');
  if (errors.adcSaturation === true) active.set('adc_saturation', 'ADC Saturation Alert');
  if (errors.ds18b20Error !== true && temp !== null) {
    if (temp >= 23) active.set('water_temperature', `Nutrient water reached ${temp.toFixed(1)}°C (alert at 23°C).`);
    else if (temp < 18 || temp > 22) active.set('water_temperature', `Nutrient water temperature (${temp.toFixed(1)}°C) is outside the configured 18–22°C range.`);
  }
  if (errors.ultrasonicError !== true && waterPct !== null && waterPct < 25) {
    active.set('water_level', `Reservoir water level is low (${waterPct.toFixed(1)}%). Refill nutrient solution.`);
  }
  return active;
}

function applySystemReading(previous, payload, deviceId, now = Date.now()) {
  const timestamp = Number(payload?.timestamp);
  const valid = Number.isFinite(timestamp) && timestamp >= 946684800000 &&
    timestamp <= now + CONFIG.futureToleranceMs && now - timestamp <= CONFIG.maxAgeMs;
  const state = previous && typeof previous === 'object'
    ? { ...previous, active: { ...(previous.active ?? {}) } }
    : { lastReadingTime: null, active: {} };
  if (!valid || (state.lastReadingTime != null && timestamp <= Number(state.lastReadingTime))) {
    return { state, changed: [], notifications: [] };
  }
  state.lastReadingTime = timestamp;
  const conditions = getConditions(payload);
  const changed = [];
  const notifications = [];

  for (const [key, message] of conditions) {
    const previousEvent = state.active[key];
    if (previousEvent && previousEvent.isResolved !== true) {
      const severity = key === 'water_temperature' && Number(payload.waterTemperature) >= 23 ? 'critical' : ISSUE[key].severity;
      if (severityRank(severity) > severityRank(previousEvent.severity)) {
        const updated = { ...previousEvent, title: ISSUE[key].title, severity, message, revision: Number(previousEvent.revision ?? 1) + 1, readingTimestamp: timestamp };
        if (key === 'water_temperature') {
          updated.temperatureLevel = 'critical';
          updated.measuredTemperature = finite(payload.waterTemperature);
          updated.configuredThreshold = 23;
          updated.peakPriority = 3;
          updated.transitions = [
            ...(previousEvent.transitions ?? []),
            { kind: 'severity_changed', level: 'critical', temperature: updated.measuredTemperature, threshold: 23, readingTimestamp: timestamp, at: now },
          ];
        }
        state.active[key] = updated;
        changed.push(updated);
        notifications.push(updated);
      }
      continue;
    }
    const definition = ISSUE[key];
    const event = {
      id: `${key}_${timestamp}`,
      alertKey: key,
      deviceId,
      alertType: key,
      title: key === 'water_temperature' && Number(payload.waterTemperature) < 23 ? 'Water Temp Warning' : definition.title,
      message: key === 'ph_sensor'
        ? payload.sensorErrors?.phUncalibrated === true
          ? 'pH electrode reading is uncalibrated or outside expected bounds.'
          : 'pH probe disconnected or ADC signal lost.'
        : key === 'ph_range' || key === 'water_temperature' || key === 'water_level'
        ? message
        : definition.message,
      sensorSource: definition.sensorSource,
      severity: key === 'water_temperature' && Number(payload.waterTemperature) < 23 ? 'warning' : definition.severity,
      timestamp: now,
      readingTimestamp: timestamp,
      isResolved: false,
      status: 'active',
      isAcknowledged: false,
      revision: 1,
    };
    if (key === 'water_temperature') {
      const temperatureLevel = Number(payload.waterTemperature) >= 23 ? 'critical' : 'high';
      event.alertType = 'water_temperature';
      event.temperatureLevel = temperatureLevel;
      event.measuredTemperature = finite(payload.waterTemperature);
      event.configuredThreshold = temperatureLevel === 'critical' ? 23 : 22;
      event.peakPriority = temperatureLevel === 'critical' ? 3 : 2;
      event.presentedPriority = 0;
      event.transitions = [{
        kind: 'started',
        level: temperatureLevel,
        temperature: event.measuredTemperature,
        threshold: event.configuredThreshold,
        readingTimestamp: timestamp,
        at: now,
      }];
    }
    state.active[key] = event;
    changed.push(event);
    notifications.push(event);
  }

  for (const [key, event] of Object.entries(state.active)) {
    if (!event || event.isResolved === true || conditions.has(key)) continue;
    const updated = { ...event, isResolved: true, status: 'resolved', resolvedAt: timestamp, readingTimestamp: timestamp, revision: Number(event.revision ?? 1) + 1 };
    state.active[key] = updated;
    changed.push(updated);
  }
  return { state, changed, notifications };
}

const ISSUE = issueDefinitions;
function severityRank(severity) {
  return ({ info: 0, warning: 1, error: 2, critical: 3, emergency: 4 })[severity] ?? 0;
}

module.exports = { applySystemReading, getConditions };
