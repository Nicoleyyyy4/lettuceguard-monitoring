const CONFIG = Object.freeze({
  min: 18,
  max: 26,
  critical: 30,
  extreme: 35,
  confirmations: 3,
  recoveryCount: 3,
  hysteresis: 1,
  maxAgeMs: 30_000,
  maxSampleGapMs: 12_000,
  futureToleranceMs: 5_000,
});

const PRIORITY = Object.freeze({ normal: 0, low: 1, high: 2, critical: 3, extreme: 4 });
const TITLE = Object.freeze({
  normal: 'TEMPERATURE RETURNED TO NORMAL',
  low: 'LOW AIR TEMPERATURE',
  high: 'HIGH AIR TEMPERATURE',
  critical: 'CRITICAL HEAT ALERT',
  extreme: 'EXTREME HEAT DETECTED',
});
const ACTION = Object.freeze({
  normal: 'The environment has returned to the configured normal air-temperature range.',
  low: 'The environment is below the configured range. Inspect the growing environment and temperature control.',
  high: 'Check ventilation, airflow, and shading.',
  critical: 'Prolonged exposure may cause lettuce heat stress. Inspect ventilation, improve airflow, check shading, and monitor the environment. Check water temperature separately.',
  extreme: 'Immediate environmental inspection is recommended. Inspect ventilation, airflow, and shading. Check water temperature separately.',
});

function emptyState() {
  return {
    version: 0,
    lastReadingTime: null,
    highCount: 0,
    criticalCount: 0,
    lowCount: 0,
    recoveryCount: 0,
    recoveryTarget: null,
    latestEvent: null,
  };
}

function classify(value) {
  if (value < CONFIG.min) return 'low';
  if (value <= CONFIG.max) return 'normal';
  if (value < CONFIG.critical) return 'high';
  if (value < CONFIG.extreme) return 'critical';
  return 'extreme';
}

function validate(payload, now) {
  const errors = payload?.sensorErrors ?? {};
  const value = payload?.airTemperature;
  const timestamp = Number(payload?.timestamp);
  if (errors.dht22Error === true || !Number.isFinite(value)) return null;
  if (value < -40 || value > 80) return null;
  if (!Number.isFinite(timestamp) || timestamp < 946684800000) return null;
  if (timestamp > now + CONFIG.futureToleranceMs || now - timestamp > CONFIG.maxAgeMs) return null;
  return { value, timestamp };
}

function resetCounts(state) {
  state.highCount = 0;
  state.criticalCount = 0;
  state.lowCount = 0;
  state.recoveryCount = 0;
  state.recoveryTarget = null;
}

function applyTemperatureReading(previousState, payload, deviceId, now = Date.now()) {
  const state = { ...emptyState(), ...(previousState ?? {}) };
  if (state.latestEvent && typeof state.latestEvent === 'object') {
    state.latestEvent = { ...state.latestEvent };
  }
  const sample = validate(payload, now);
  if (!sample) {
    resetCounts(state);
    return { state, changed: false, notification: null };
  }
  if (state.lastReadingTime != null && sample.timestamp <= Number(state.lastReadingTime)) {
    return { state, changed: false, notification: null };
  }
  if (state.lastReadingTime != null && sample.timestamp - Number(state.lastReadingTime) > CONFIG.maxSampleGapMs) {
    resetCounts(state);
  }
  state.lastReadingTime = sample.timestamp;
  state.highCount = sample.value > CONFIG.max ? Number(state.highCount) + 1 : 0;
  state.criticalCount = sample.value >= CONFIG.critical ? Number(state.criticalCount) + 1 : 0;
  state.lowCount = sample.value < CONFIG.min ? Number(state.lowCount) + 1 : 0;

  const current = state.latestEvent?.isResolved === false
    ? state.latestEvent.temperatureLevel
    : 'normal';
  const raw = classify(sample.value);
  let escalation = null;
  if (raw === 'extreme') escalation = 'extreme';
  else if (state.criticalCount >= CONFIG.confirmations) escalation = 'critical';
  else if (state.highCount >= CONFIG.confirmations) escalation = 'high';
  else if (state.lowCount >= CONFIG.confirmations && current === 'normal') escalation = 'low';

  if (escalation && PRIORITY[escalation] > PRIORITY[current]) {
    const transition = updateEvent(state, escalation, sample, deviceId, now);
    state.recoveryCount = 0;
    state.recoveryTarget = null;
    state.version = Number(state.version) + 1;
    return { state, changed: true, notification: transition.newPeak ? transition.event : null };
  }
  if (current === 'normal') return { state, changed: false, notification: null };

  let target = null;
  if (current === 'extreme' && sample.value < CONFIG.extreme - CONFIG.hysteresis) {
    target = sample.value >= CONFIG.critical - CONFIG.hysteresis ? 'critical' : raw;
  } else if (current === 'critical' && sample.value < CONFIG.critical - CONFIG.hysteresis) {
    target = raw;
  } else if (current === 'high' && sample.value <= CONFIG.max) {
    target = raw;
  } else if (current === 'low' && sample.value >= CONFIG.min + CONFIG.hysteresis) {
    target = raw;
  }
  if (!target || target === current) {
    state.recoveryCount = 0;
    state.recoveryTarget = null;
    return { state, changed: false, notification: null };
  }
  state.recoveryCount = state.recoveryTarget === target ? Number(state.recoveryCount) + 1 : 1;
  state.recoveryTarget = target;
  if (state.recoveryCount < CONFIG.recoveryCount) return { state, changed: false, notification: null };

  updateEvent(state, target, sample, deviceId, now);
  resetCounts(state);
  state.version = Number(state.version) + 1;
  return { state, changed: true, notification: null };
}

function updateEvent(state, target, sample, deviceId, now) {
  const previous = state.latestEvent?.isResolved === false ? state.latestEvent : null;
  const recovering = target === 'normal';
  const peak = Math.max(PRIORITY[target], previous?.peakPriority ?? 0);
  const newPeak = peak > (previous?.peakPriority ?? 0);
  const event = {
    id: previous?.id ?? `air_temperature_${sample.timestamp}`,
    title: TITLE[target],
    message: `Air Temperature: ${sample.value.toFixed(1)}°C. ${ACTION[target]}`,
    sensorSource: 'DHT22',
    severity: target === 'normal' ? 'info' : target === 'low' || target === 'high' ? 'warning' : target === 'critical' ? 'critical' : 'emergency',
    timestamp: previous?.timestamp ?? now,
    isResolved: recovering,
    deviceId,
    alertType: 'air_temperature',
    temperatureLevel: target,
    measuredTemperature: sample.value,
    configuredThreshold: ({ normal: 26, low: 18, high: 26, critical: 30, extreme: 35 })[target],
    readingTimestamp: sample.timestamp,
    status: recovering ? 'resolved' : 'active',
    isAcknowledged: newPeak ? false : previous?.isAcknowledged ?? false,
    acknowledgedAt: newPeak ? null : previous?.acknowledgedAt ?? null,
    resolvedAt: recovering ? sample.timestamp : null,
    isDemo: false,
    revision: (previous?.revision ?? 0) + 1,
    peakPriority: peak,
    presentedPriority: previous?.presentedPriority ?? 0,
    transitions: [
      ...(previous?.transitions ?? []),
      {
        kind: recovering ? 'resolved' : previous ? 'severity_changed' : 'started',
        level: target,
        temperature: sample.value,
        threshold: ({ normal: 26, low: 18, high: 26, critical: 30, extreme: 35 })[target],
        readingTimestamp: sample.timestamp,
        at: now,
      },
    ],
  };
  state.latestEvent = event;
  return { event, newPeak };
}

function applyTemperatureAction(previousState, eventId, action, priority, now) {
  const state = { ...emptyState(), ...(previousState ?? {}) };
  const event = state.latestEvent;
  if (!event || event.id !== eventId || event.isResolved === true) {
    return { state, changed: false, event: null };
  }
  const updated = { ...event, transitions: [...(event.transitions ?? [])] };
  if (action === 'acknowledge' && !updated.isAcknowledged &&
      (priority == null || Number(priority) === Number(updated.peakPriority))) {
    updated.isAcknowledged = true;
    updated.acknowledgedAt = now;
    updated.revision = Number(updated.revision ?? 0) + 1;
    updated.transitions.push({ kind: 'acknowledged', at: now });
  } else if (action === 'presented' && Number(priority) > Number(updated.presentedPriority ?? 0) &&
      Number(priority) <= Number(updated.peakPriority ?? 0)) {
    updated.presentedPriority = Number(priority);
    updated.revision = Number(updated.revision ?? 0) + 1;
    updated.transitions.push({ kind: 'presented', priority: Number(priority), at: now });
  } else {
    return { state, changed: false, event: null };
  }
  state.latestEvent = updated;
  state.version = Number(state.version ?? 0) + 1;
  return { state, changed: true, event: updated };
}

module.exports = { CONFIG, emptyState, applyTemperatureReading, applyTemperatureAction };
