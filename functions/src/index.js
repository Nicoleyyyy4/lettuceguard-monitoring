const { getApps, initializeApp } = require('firebase-admin/app');
const { getDatabaseWithUrl } = require('firebase-admin/database');
const { getMessaging } = require('firebase-admin/messaging');
const { onValueCreated, onValueWritten } = require('firebase-functions/v2/database');
const { logger } = require('firebase-functions');
const { applyTemperatureAction, applyTemperatureReading } = require('./temperature_detector');
const { applySystemReading } = require('./system_alert_detector');
const {
  chunkEntries,
  isInvalidInstallationError,
  partitionNotificationTargets,
} = require('./notification_targets');

const databaseUrl = 'https://lettuceguard-bd1f4-default-rtdb.firebaseio.com';
const app = getApps()[0] ?? initializeApp({ databaseURL: databaseUrl });
const db = getDatabaseWithUrl(databaseUrl, app);

exports.evaluateAirTemperature = onValueWritten(
  { ref: '/devices/{deviceId}/current', region: 'us-central1' },
  async (event) => {
    const payload = event.data.after.val();
    if (!payload || typeof payload !== 'object') return;
    const deviceId = event.params.deviceId;
    const stateRef = db.ref(`/devices/${deviceId}/alerts/air_temperature/state`);
    const transaction = await stateRef.transaction((state) => {
      const evaluated = applyTemperatureReading(state, payload, deviceId, Date.now());
      return JSON.stringify(state ?? {}) === JSON.stringify(evaluated.state)
        ? undefined
        : evaluated.state;
    }, undefined, false);
    if (transaction.committed) {
      const state = transaction.snapshot.val();
      const alert = state?.latestEvent;
      if (alert) {
        const eventRef = db.ref(
          `/devices/${deviceId}/alerts/air_temperature/events/${alert.id}`,
        );
        await eventRef.transaction((existing) => {
          if (existing && Number(existing.revision ?? 0) >= Number(alert.revision ?? 0)) {
            return;
          }
          return alert;
        }, undefined, false);

        const lastTransition = alert.transitions?.at(-1);
        const isNewAbnormalTransition =
          alert.isResolved !== true &&
          alert.readingTimestamp === Number(payload.timestamp) &&
          ['started', 'severity_changed'].includes(lastTransition?.kind);
        if (isNewAbnormalTransition) await deliverAlert(deviceId, alert);
      }
    }
    await evaluateSystemAlerts(deviceId, payload);
  },
);

exports.processTemperatureAlertAction = onValueCreated(
  { ref: '/devices/{deviceId}/alerts/air_temperature/{actionType}/{eventId}/{uid}/{requestId}', region: 'us-central1' },
  async (event) => {
    const { deviceId, actionType, eventId, uid } = event.params;
    if (!['ack_requests', 'presentation_requests'].includes(actionType)) return;
    const assignment = (await db.ref(`/deviceUsers/${deviceId}/${uid}`).get()).val();
    if (assignment !== true) {
      logger.warn('Rejected temperature alert action from unassigned user', { deviceId, uid, eventId });
      return;
    }
    const request = event.data.val() ?? {};
    const action = actionType === 'ack_requests' ? 'acknowledge' : 'presented';
    const stateRef = db.ref(`/devices/${deviceId}/alerts/air_temperature/state`);
    const transaction = await stateRef.transaction((state) => {
      const result = applyTemperatureAction(
        state,
        eventId,
        action,
        request.priority == null ? null : Number(request.priority),
        Number(request.at) || Date.now(),
      );
      return result.changed ? result.state : undefined;
    }, undefined, false);
    if (!transaction.committed) return;
    const alert = transaction.snapshot.val()?.latestEvent;
    if (!alert || alert.id !== eventId) return;
    const eventRef = db.ref(`/devices/${deviceId}/alerts/air_temperature/events/${eventId}`);
    await eventRef.transaction((existing) =>
      existing && Number(existing.revision ?? 0) >= Number(alert.revision ?? 0)
        ? undefined
        : alert,
    undefined, false);
  },
);

async function evaluateSystemAlerts(deviceId, payload) {
  const stateRef = db.ref(`/devices/${deviceId}/alerts/system_state`);
  const transaction = await stateRef.transaction((state) => {
    const evaluated = applySystemReading(state, payload, deviceId, Date.now());
    return JSON.stringify(state ?? {}) === JSON.stringify(evaluated.state)
      ? undefined
      : evaluated.state;
  }, undefined, false);
  if (!transaction.committed) return;
  const active = transaction.snapshot.val()?.active ?? {};
  const sampleTime = Number(payload.timestamp);
  await Promise.all(Object.values(active).filter(Boolean).map(async (alert) => {
    const eventRef = db.ref(`/devices/${deviceId}/alerts/events/${alert.id}`);
    await eventRef.transaction((existing) => {
      if (existing && Number(existing.revision ?? 0) >= Number(alert.revision ?? 0)) return;
      return { ...alert, isAcknowledged: alert.isAcknowledged ?? existing?.isAcknowledged ?? false };
    }, undefined, false);
    if (alert.isResolved !== true && Number(alert.readingTimestamp) === sampleTime) {
      await deliverAlert(deviceId, alert);
    }
  }));
}

async function deliverAlert(deviceId, alert) {
  const notificationId = `${alert.id}_${alert.revision}`;
  const receiptRef = db.ref(
    `/devices/${deviceId}/alerts/notificationReceipts/${notificationId}`,
  );
  const now = Date.now();
  const claim = await receiptRef.transaction((receipt) => {
    if (receipt?.status === 'sent') return;
    if (receipt?.status === 'sending' && now - Number(receipt.startedAt) < 120_000) return;
    return { status: 'sending', startedAt: now, alertId: alert.id, revision: alert.revision };
  }, undefined, false);
  if (!claim.committed) return;

  const assignments = (await db.ref(`/deviceUsers/${deviceId}`).get()).val() ?? {};
  const tokensByUser = await Promise.all(
    Object.entries(assignments)
      .filter(([, assigned]) => assigned === true)
      .map(async ([uid]) => {
        const snapshot = await db.ref(`/users/${uid}/fcmTokens`).get();
        return { uid, tokens: snapshot.val() ?? {} };
      }),
  );
  const records = tokensByUser.flatMap(({ uid, tokens }) =>
    Object.entries(tokens)
      .map(([key, record]) => ({ uid, key, ...record })),
  );
  const targets = partitionNotificationTargets(records);
  if (targets.fids.length === 0 && targets.tokens.length === 0) {
    await receiptRef.set({ status: 'no_recipients', alertId: alert.id, revision: alert.revision, updatedAt: now });
    logger.warn('No authorized FCM recipients configured for device alert', { deviceId, alertId: alert.id });
    return;
  }

  const critical = ['critical', 'emergency'].includes(alert.severity);
  const channelId = critical
    ? 'lettuceguard_critical_alerts_v1'
    : 'lettuceguard_warning_alerts_v1';
  try {
    const notificationPayload = {
      notification: { title: alert.title, body: alert.message },
      data: {
        alertId: String(alert.id),
        deviceId: String(deviceId),
        severity: String(alert.severity),
      },
      android: {
        priority: 'high',
        notification: { channelId, sound: 'default', priority: 'high', defaultVibrateTimings: true },
      },
      apns: { payload: { aps: { sound: 'default' } } },
    };
    const removals = [];
    const batchResults = await Promise.all(
      [
        { field: 'fids', entries: targets.fids },
        { field: 'tokens', entries: targets.tokens },
      ].flatMap(({ field, entries }) =>
        chunkEntries(entries, 500).map(async (batch) => {
          const result = await getMessaging().sendEachForMulticast({
            [field]: batch.map((entry) => entry.target),
            ...notificationPayload,
          });
          result.responses.forEach((response, index) => {
            if (!response.success && isInvalidInstallationError(response.error?.code)) {
              const entry = batch[index];
              removals.push(db.ref(`/users/${entry.uid}/fcmTokens/${entry.key}`).remove());
            }
          });
          return { successCount: result.successCount, failureCount: result.failureCount };
        }),
      ),
    );
    await Promise.all(removals);
    await receiptRef.set({
      status: 'sent',
      alertId: alert.id,
      revision: alert.revision,
      successCount: batchResults.reduce((sum, batch) => sum + batch.successCount, 0),
      failureCount: batchResults.reduce((sum, batch) => sum + batch.failureCount, 0),
      updatedAt: Date.now(),
    });
  } catch (error) {
    await receiptRef.set({ status: 'failed', alertId: alert.id, revision: alert.revision, errorCode: error.code ?? 'unknown', updatedAt: Date.now() });
    logger.error('FCM delivery failed for device alert', { deviceId, alertId: alert.id, error });
    throw error;
  }
}
