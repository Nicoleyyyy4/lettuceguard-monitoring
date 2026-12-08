import temperatureDetector from "../../functions/src/temperature_detector.js";
import systemDetector from "../../functions/src/system_alert_detector.js";
import notificationTargets from "../../functions/src/notification_targets.js";

const { applyTemperatureAction, applyTemperatureReading } = temperatureDetector;
const { applySystemReading } = systemDetector;
const { isInvalidInstallationError, partitionNotificationTargets } = notificationTargets;

const TOKEN_SCOPE = [
  "https://www.googleapis.com/auth/userinfo.email",
  "https://www.googleapis.com/auth/firebase.database",
  "https://www.googleapis.com/auth/firebase.messaging",
].join(" ");
const TOKEN_CACHE_KEY = "google_oauth_token_v1";
const PENDING_DELIVERY_KEY = "pending_fcm_delivery_v1";
const DELIVERY_QUEUE_KEY = "fcm_delivery_queue_v1";
const RECEIPT_RETRY_MS = 120_000;
const MAX_FCM_SENDS_PER_ALARM = 4;
const MAX_USERS_PER_DELIVERY_BATCH = 5;
const MAX_CAS_ATTEMPTS = 5;
const MAX_SUBREQUESTS_PER_CYCLE = 45;
const CYCLE_NETWORK_BUDGET_MS = 8_000;
const ALERT_DELIVERY_MAX_AGE_MS = 30_000;
const TERMINAL_RECEIPTS = ['sent', 'no_recipients', 'failed', 'partial_failure', 'expired', 'cancelled'];

export default {
  async fetch() {
    // The only control path is the scheduled Worker binding below. No public
    // HTTP endpoint can start or operate a monitor instance.
    return new Response("Not found", { status: 404 });
  },

  async scheduled(_controller, env) {
    if (env.MONITOR_ENABLED !== "true") return;
    const id = env.MONITOR.idFromName(required(env.DEVICE_ID, "DEVICE_ID"));
    const monitor = env.MONITOR.get(id);
    const response = await monitor.fetch("https://internal/bootstrap", { method: "POST" });
    await response.body?.cancel();
    if (!response.ok) throw new Error(`Monitor bootstrap failed (${response.status}).`);
  },
};

export class MonitoringDurableObject {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
    const fetcher = env.FETCH ?? globalThis.fetch.bind(globalThis);
    this.requestCount = 0;
    this.fetcher = (input, init) => {
      if (++this.requestCount > MAX_SUBREQUESTS_PER_CYCLE) {
        throw new Error("cycle_subrequest_budget_exhausted");
      }
      return fetcher(input, init);
    };
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (request.method !== "POST" || url.pathname !== "/bootstrap") {
      return new Response("Not found", { status: 404 });
    }
    if (this.env.MONITOR_ENABLED !== "true") return new Response("Monitor paused", { status: 409 });
    const deviceId = required(this.env.DEVICE_ID, "DEVICE_ID");
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(deviceId)) {
      return new Response("Invalid device configuration", { status: 500 });
    }
    if ((await this.ctx.storage.getAlarm()) == null) {
      await this.ctx.storage.setAlarm(Date.now() + 1_000);
    }
    return new Response("Monitor ready", { status: 202 });
  }

  async alarm() {
    if (this.env.MONITOR_ENABLED !== "true") {
      await this.ctx.storage.deleteAlarm();
      return;
    }
    try {
      await this.pollOnce();
    } catch (error) {
      // Never log credentials, access tokens, registration IDs, or database
      // response bodies. Cloudflare invocation logs retain this error text.
      console.error("LettuceGuard monitor cycle failed", safeErrorCode(error));
    } finally {
      const interval = boundedPollInterval(this.env.POLL_INTERVAL_MS);
      await this.ctx.storage.setAlarm(Date.now() + interval);
    }
  }

  async pollOnce() {
    this.requestCount = 0;
    this.cycleSignal = AbortSignal.timeout(CYCLE_NETWORK_BUDGET_MS);
    const config = readConfig(this.env);
    const token = await this.googleAccessToken(config);
    const current = await this.readDatabase(config, token, `devices/${config.deviceId}/current`);
    const payload = current.value;
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
      await this.processDeliveryQueue(config, token);
      return;
    }

    const temperature = await this.transformDatabaseNode(
      config,
      token,
      `devices/${config.deviceId}/alerts/air_temperature/state`,
      (state) => {
        const result = applyTemperatureReading(state, payload, config.deviceId, Date.now());
        return { value: result.state, changed: jsonDifferent(state, result.state), notification: result.notification };
      },
    );
    const temperatureAlert = temperature.value?.latestEvent;
    if (temperatureAlert) {
      if (temperature.notification) await this.enqueueDelivery(temperature.notification);
      await this.mirrorEvent(
        config,
        token,
        `devices/${config.deviceId}/alerts/air_temperature/events/${temperatureAlert.id}`,
        temperatureAlert,
      );
      await this.processTemperatureActions(config, token, temperature.value);
    }

    const system = await this.transformDatabaseNode(
      config,
      token,
      `devices/${config.deviceId}/alerts/system_state`,
      (state) => {
        const result = applySystemReading(state, payload, config.deviceId, Date.now());
        return { value: result.state, changed: jsonDifferent(state, result.state), notifications: result.notifications };
      },
    );
    const activeAlerts = Object.values(system.value?.active ?? {}).filter(Boolean);
    for (const alert of system.notifications ?? []) await this.enqueueDelivery(alert);
    for (const alert of activeAlerts) {
      await this.mirrorEvent(
        config,
        token,
        `devices/${config.deviceId}/alerts/events/${alert.id}`,
        alert,
      );
    }
    // Detection runs before delivery retries. A failed FCM request cannot stop
    // this cycle's fresh sample from reaching the existing state machines.
    await this.processDeliveryQueue(config, token);
  }

  async googleAccessToken(config) {
    const now = Date.now();
    const cached = await this.ctx.storage.get(TOKEN_CACHE_KEY);
    if (cached?.accessToken && Number(cached.expiresAt) > now + 60_000) {
      return cached.accessToken;
    }

    const account = parseServiceAccount(this.env.GOOGLE_SERVICE_ACCOUNT_JSON);
    if (account.project_id !== config.projectId) {
      throw new Error("service_account_project_mismatch");
    }
    const assertion = await createServiceAssertion(account, now);
    const response = await this.fetcher(account.token_uri || "https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      signal: this.cycleSignal ?? AbortSignal.timeout(10_000),
      body: new URLSearchParams({
        grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
        assertion,
      }),
    });
    if (!response.ok) throw new Error(`oauth_http_${response.status}`);
    const body = await response.json();
    if (typeof body.access_token !== "string" || !Number.isFinite(Number(body.expires_in))) {
      throw new Error("oauth_response_invalid");
    }
    await this.ctx.storage.put(TOKEN_CACHE_KEY, {
      accessToken: body.access_token,
      expiresAt: now + Number(body.expires_in) * 1000,
    });
    return body.access_token;
  }

  async readDatabase(config, token, path, withEtag = false) {
    const headers = { authorization: `Bearer ${token}` };
    if (withEtag) headers["X-Firebase-ETag"] = "true";
    const response = await this.fetcher(databaseUrl(config, path), {
      headers,
      signal: this.cycleSignal ?? AbortSignal.timeout(10_000),
    });
    if (!response.ok) throw new Error(`rtdb_get_http_${response.status}`);
    return { value: await response.json(), etag: response.headers.get("etag") };
  }

  async writeDatabase(config, token, path, value, etag) {
    const response = await this.fetcher(databaseUrl(config, path), {
      method: "PUT",
      headers: {
        authorization: `Bearer ${token}`,
        "content-type": "application/json",
        "if-match": etag ?? "null_etag",
      },
      body: JSON.stringify(value),
      signal: this.cycleSignal ?? AbortSignal.timeout(10_000),
    });
    await response.body?.cancel();
    if (response.status === 412) return false;
    if (!response.ok) throw new Error(`rtdb_put_http_${response.status}`);
    return true;
  }

  async transformDatabaseNode(config, token, path, transform) {
    for (let attempt = 0; attempt < MAX_CAS_ATTEMPTS; attempt++) {
      const current = await this.readDatabase(config, token, path, true);
      const result = transform(current.value);
      if (!result.changed) return { ...result, value: current.value, changed: false };
      if (await this.writeDatabase(config, token, path, result.value, current.etag)) {
        return { ...result, value: result.value, changed: true };
      }
    }
    throw new Error("rtdb_cas_contention");
  }

  async mirrorEvent(config, token, path, event) {
    await this.transformDatabaseNode(config, token, path, (existing) => {
      if (Number(existing?.revision ?? 0) >= Number(event.revision ?? 0)) {
        return { value: existing, changed: false };
      }
      return { value: event, changed: true };
    });
  }

  async processTemperatureActions(config, token, state) {
    const event = state?.latestEvent;
    if (!event || event.isResolved === true) return;
    const devicePath = `devices/${config.deviceId}`;
    const assignments = (await this.readDatabase(config, token, `deviceUsers/${config.deviceId}`)).value ?? {};
    for (const actionType of ["ack_requests", "presentation_requests"]) {
      const requestPath = `${devicePath}/alerts/air_temperature/${actionType}/${event.id}`;
      const users = (await this.readDatabase(config, token, requestPath)).value ?? {};
      const eventState = state.latestEvent;
      let actionHandled = false;
      for (const [uid, requests] of Object.entries(users)) {
        if (assignments[uid] !== true || !requests || typeof requests !== "object") continue;
        const eligibleRequests = Object.values(requests)
          .filter((request) => request && typeof request === "object")
          .sort((a, b) => Number(a.at ?? 0) - Number(b.at ?? 0));
        const request = eligibleRequests.find((candidate) => actionType === "ack_requests"
          ? !eventState.isAcknowledged && (candidate.priority == null || Number(candidate.priority) === Number(eventState.peakPriority))
          : Number(candidate.priority) > Number(eventState.presentedPriority ?? 0) && Number(candidate.priority) <= Number(eventState.peakPriority ?? 0));
        if (request) {
          const action = actionType === "ack_requests" ? "acknowledge" : "presented";
          const updated = await this.transformDatabaseNode(
            config,
            token,
            `${devicePath}/alerts/air_temperature/state`,
            (existing) => {
              const result = applyTemperatureAction(
                existing,
                event.id,
                action,
                request?.priority == null ? null : Number(request.priority),
                Number(request?.at) || Date.now(),
              );
              return { value: result.state, changed: result.changed };
            },
          );
          if (updated.value?.latestEvent?.id === event.id) {
            await this.mirrorEvent(
              config,
              token,
              `${devicePath}/alerts/air_temperature/events/${event.id}`,
              updated.value.latestEvent,
            );
          }
          if (updated.changed) {
            actionHandled = true;
            break;
          }
        }
        if (actionHandled) break;
      }
    }
  }

  async enqueueDelivery(alert) {
    const queue = (await this.ctx.storage.get(DELIVERY_QUEUE_KEY)) ?? [];
    if (!queue.some((entry) => entry.id === alert.id && entry.revision === alert.revision)) {
      queue.push(alert);
      await this.ctx.storage.put(DELIVERY_QUEUE_KEY, queue);
    }
  }

  async processDeliveryQueue(config, token) {
    if (!(await this.ctx.storage.get(PENDING_DELIVERY_KEY))) {
      const queue = (await this.ctx.storage.get(DELIVERY_QUEUE_KEY)) ?? [];
      if (queue.length && await this.beginDelivery(config, token, queue[0])) {
        queue.shift();
        await this.ctx.storage.put(DELIVERY_QUEUE_KEY, queue);
      }
    }
    await this.resumePendingDelivery(config, token);
  }

  async beginDelivery(config, token, alert) {
    if (await this.ctx.storage.get(PENDING_DELIVERY_KEY)) return false;
    const notificationId = `${alert.id}_${alert.revision}`;
    const receiptPath = `devices/${config.deviceId}/alerts/notificationReceipts/${notificationId}`;
    const claim = await this.transformDatabaseNode(config, token, receiptPath, (receipt) => {
      const now = Date.now();
      if (TERMINAL_RECEIPTS.includes(receipt?.status)) {
        return { value: receipt, changed: false };
      }
      if (receipt?.status === "sending" && now - Number(receipt.startedAt) < RECEIPT_RETRY_MS) {
        return { value: receipt, changed: false };
      }
      return {
        value: { status: "sending", startedAt: now, alertId: alert.id, revision: alert.revision },
        changed: true,
      };
    });
    if (!claim.changed) return TERMINAL_RECEIPTS.includes(claim.value?.status);

    const assignments = (await this.readDatabase(config, token, `deviceUsers/${config.deviceId}`)).value ?? {};
    const userIds = Object.keys(assignments).filter((uid) => assignments[uid] === true);
    if (userIds.length === 0) {
      await this.writeReceipt(config, token, receiptPath, {
        status: "no_recipients", alertId: alert.id, revision: alert.revision, updatedAt: Date.now(),
      });
      return true;
    }
    await this.ctx.storage.put(PENDING_DELIVERY_KEY, {
      receiptPath,
      alertId: alert.id,
      revision: alert.revision,
      expiresAt: (Number.isFinite(alert.readingTimestamp) ? alert.readingTimestamp : Date.now()) + ALERT_DELIVERY_MAX_AGE_MS,
      alert: {
        id: String(alert.id),
        deviceId: String(alert.deviceId),
        severity: String(alert.severity),
        alertType: alert.alertType ?? null,
        title: String(alert.title),
        body: String(alert.message),
      },
      userIds,
      userOffset: 0,
      recipients: [],
      offset: 0,
      successCount: 0,
      failureCount: 0,
    });
    return true;
  }

  async resumePendingDelivery(config, token) {
    const pending = await this.ctx.storage.get(PENDING_DELIVERY_KEY);
    if (!pending) return;
    await this.sendPendingTargets(config, token, pending);
  }

  async sendPendingTargets(config, token, pending) {
    // Old, unbounded retries must never make a phone alarm about stale telemetry.
    // Migration-era pending entries without an expiry are conservatively expired.
    let terminal = Number(pending.expiresAt ?? 0) <= Date.now() ? 'expired' : null;
    if (!terminal && pending.alert.alertType) {
      const eventPath = pending.alert.alertType === 'air_temperature'
        ? `alerts/air_temperature/events/${pending.alertId}` : `alerts/events/${pending.alertId}`;
      const canonical = (await this.readDatabase(config, token, `devices/${config.deviceId}/${eventPath}`)).value;
      if (!canonical || canonical.isResolved === true || canonical.isAcknowledged === true ||
          canonical.severity !== pending.alert.severity) terminal = 'cancelled';
    }
    if (terminal) {
      await this.writeReceipt(config, token, pending.receiptPath, {
        status: terminal, alertId: pending.alertId, revision: pending.revision,
        successCount: pending.successCount, failureCount: pending.failureCount, updatedAt: Date.now(),
      });
      await this.ctx.storage.delete(PENDING_DELIVERY_KEY);
      return;
    }
    if (Number(pending.retryAt ?? 0) > Date.now()) return;
    if (pending.offset >= pending.recipients.length && pending.userOffset < pending.userIds.length) {
      const users = pending.userIds.slice(
        pending.userOffset,
        pending.userOffset + MAX_USERS_PER_DELIVERY_BATCH,
      );
      const tokenNodes = await Promise.all(users.map(async (uid) => ({
        uid,
        values: (await this.readDatabase(config, token, `users/${uid}/fcmTokens`)).value ?? {},
      })));
      const records = tokenNodes.flatMap(({ uid, values }) =>
        // uid/key are trusted path metadata; a user-controlled record cannot
        // redirect invalid-token cleanup to another user's database node.
        Object.entries(values).map(([key, record]) => ({ ...record, uid, key })),
      );
      const targets = partitionNotificationTargets(records);
      pending.recipients = [
        ...targets.fids.map((entry) => ({ ...entry, kind: "fid" })),
        ...targets.tokens.map((entry) => ({ ...entry, kind: "token" })),
      ];
      pending.userOffset += users.length;
      pending.offset = 0;
      await this.ctx.storage.put(PENDING_DELIVERY_KEY, pending);
    }
    if (pending.offset >= pending.recipients.length) {
      if (pending.userOffset < pending.userIds.length) {
        await this.ctx.storage.put(PENDING_DELIVERY_KEY, pending);
        return;
      }
      await this.writeReceipt(config, token, pending.receiptPath, {
        status: pending.failureCount > 0
          ? pending.successCount > 0 ? "partial_failure" : "failed"
          : pending.successCount === 0 ? "no_recipients" : "sent",
        alertId: pending.alertId,
        revision: pending.revision,
        successCount: pending.successCount,
        failureCount: pending.failureCount,
        updatedAt: Date.now(),
      });
      await this.ctx.storage.delete(PENDING_DELIVERY_KEY);
      return;
    }
    const stop = Math.min(pending.offset + MAX_FCM_SENDS_PER_ALARM, pending.recipients.length);
    const critical = ["critical", "emergency"].includes(pending.alert.severity);
    const emergency = pending.alert.severity === "emergency";
    const channelId = emergency ? "lettuceguard_emergency_alerts_v2" : critical
      ? "lettuceguard_critical_alerts_v2"
      : "lettuceguard_warning_alerts_v2";
    for (let index = pending.offset; index < stop; index++) {
      const recipient = pending.recipients[index];
      // A delivery can span alarms. Assignment revocation, logout and token
      // rotation must take effect before any subsequent send or retry.
      const assigned = (await this.readDatabase(
        config, token, `deviceUsers/${config.deviceId}/${recipient.uid}`,
      )).value;
      const registration = assigned === true
        ? (await this.readDatabase(config, token, `users/${recipient.uid}/fcmTokens/${recipient.key}`)).value
        : null;
      if (assigned !== true || registration?.[recipient.kind] !== recipient.target) {
        pending.offset = index + 1;
        await this.ctx.storage.put(PENDING_DELIVERY_KEY, pending);
        continue;
      }
      const message = {
        message: {
          [recipient.kind]: recipient.target,
          data: {
            alertId: pending.alert.id,
            deviceId: pending.alert.deviceId,
            severity: pending.alert.severity,
            notificationId: `${pending.alertId}_${pending.revision}`,
          },
          notification: { title: pending.alert.title, body: pending.alert.body },
          android: {
            priority: "HIGH",
            ttl: `${Math.max(1, Math.floor((pending.expiresAt - Date.now()) / 1000))}s`,
            notification: {
              channel_id: channelId,
              tag: `${pending.alertId}_${pending.revision}`,
              sound: emergency ? "lg_emergency" : critical ? "lg_critical" : "lg_warning",
              default_vibrate_timings: true,
              notification_priority: "PRIORITY_HIGH",
            },
          },
          apns: { payload: { aps: { sound: "default" } } },
        },
      };
      let response;
      try {
        response = await this.fetcher(
        `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(config.projectId)}/messages:send`,
        {
          method: "POST",
          headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
          body: JSON.stringify(message),
          signal: this.cycleSignal ?? AbortSignal.timeout(10_000),
        },
        );
      } catch {
        await this.deferDelivery(pending);
        throw new Error("fcm_network_failure");
      }
      if (response.ok) {
        await response.body?.cancel();
        pending.retryCount = 0;
        pending.retryAt = 0;
        pending.successCount++;
        pending.offset = index + 1;
        await this.ctx.storage.put(PENDING_DELIVERY_KEY, pending);
        continue;
      }
      const payload = await response.json().catch(() => null);
      const fcmCode = payload?.error?.details?.find((detail) => detail?.errorCode)?.errorCode;
      if (fcmCode === "UNREGISTERED" || isInvalidInstallationError(fcmCode)) {
        await this.removeInvalidTarget(config, token, recipient);
      }
      if (response.status >= 500 || response.status === 429) {
        await this.deferDelivery(pending, response.headers.get("retry-after"));
        throw new Error("fcm_retryable_failure");
      }
      pending.failureCount++;
      pending.offset = index + 1;
      await this.ctx.storage.put(PENDING_DELIVERY_KEY, pending);
    }
    await this.ctx.storage.put(PENDING_DELIVERY_KEY, pending);
  }

  async deferDelivery(pending, retryAfter) {
    pending.retryCount = Number(pending.retryCount ?? 0) + 1;
    const now = Date.now();
    const suppliedDelay = /^\d+$/.test(retryAfter ?? "")
      ? Number(retryAfter) * 1000
      : Date.parse(retryAfter) - now;
    const backoff = Math.min(900_000, 60_000 * 2 ** Math.min(pending.retryCount - 1, 4));
    pending.retryAt = now + Math.max(backoff, Number.isFinite(suppliedDelay) ? suppliedDelay : 0);
    await this.ctx.storage.put(PENDING_DELIVERY_KEY, pending);
  }

  async removeInvalidTarget(config, token, recipient) {
    const path = `users/${recipient.uid}/fcmTokens/${recipient.key}`;
    const current = await this.readDatabase(config, token, path, true);
    if (current.value?.[recipient.kind === "fid" ? "fid" : "token"] !== recipient.target) return;
    const response = await this.fetcher(databaseUrl(config, path), {
      method: "DELETE",
      headers: { authorization: `Bearer ${token}`, "if-match": current.etag ?? "null_etag" },
      signal: this.cycleSignal ?? AbortSignal.timeout(10_000),
    });
    await response.body?.cancel();
    if (response.status !== 412 && !response.ok) throw new Error(`rtdb_delete_http_${response.status}`);
  }

  async writeReceipt(config, token, path, value) {
    await this.transformDatabaseNode(config, token, path, () => ({ value, changed: true }));
  }
}

async function createServiceAssertion(account, now) {
  const header = base64UrlJson({ alg: "RS256", typ: "JWT" });
  const claims = base64UrlJson({
    iss: account.client_email,
    scope: TOKEN_SCOPE,
    aud: account.token_uri || "https://oauth2.googleapis.com/token",
    iat: Math.floor(now / 1000),
    exp: Math.floor(now / 1000) + 3_600,
  });
  const unsigned = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(account.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  return `${unsigned}.${base64UrlBytes(new Uint8Array(signature))}`;
}

function parseServiceAccount(raw) {
  if (typeof raw !== "string" || raw.length > 5_000) throw new Error("service_account_secret_missing_or_too_large");
  let account;
  try { account = JSON.parse(raw); } catch { throw new Error("service_account_secret_invalid_json"); }
  if (
    typeof account.client_email !== "string" || !account.client_email.endsWith(".iam.gserviceaccount.com") ||
    typeof account.project_id !== "string" ||
    typeof account.private_key !== "string" || !account.private_key.includes("PRIVATE KEY") ||
    typeof account.token_uri !== "string" || account.token_uri !== "https://oauth2.googleapis.com/token"
  ) throw new Error("service_account_secret_invalid_fields");
  return account;
}

function readConfig(env) {
  const projectId = required(env.FIREBASE_PROJECT_ID, "FIREBASE_PROJECT_ID");
  const deviceId = required(env.DEVICE_ID, "DEVICE_ID");
  const database = new URL(required(env.FIREBASE_DATABASE_URL, "FIREBASE_DATABASE_URL"));
  if (
    database.protocol !== "https:" || database.pathname !== "/" || database.search || database.hash ||
    database.username || database.password || database.port ||
    !/(?:^|\.)firebaseio\.com$/.test(database.hostname) &&
    !/(?:^|\.)firebasedatabase\.app$/.test(database.hostname)
  ) {
    throw new Error("firebase_database_url_invalid");
  }
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(deviceId) || !/^[a-z0-9-]{3,128}$/.test(projectId)) {
    throw new Error("firebase_project_or_device_id_invalid");
  }
  return { projectId, deviceId, databaseUrl: database.toString().replace(/\/$/, "") };
}

function databaseUrl(config, path) {
  const safePath = path.split("/").map(encodeURIComponent).join("/");
  return `${config.databaseUrl}/${safePath}.json`;
}

function base64UrlJson(value) {
  return base64UrlBytes(new TextEncoder().encode(JSON.stringify(value)));
}

function base64UrlBytes(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function pemToArrayBuffer(pem) {
  const encoded = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const binary = atob(encoded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

function boundedPollInterval(raw) {
  const number = Number(raw);
  if (!Number.isFinite(number)) return 3_000;
  return Math.max(2_500, Math.min(10_000, Math.floor(number)));
}

function required(value, name) {
  if (typeof value !== "string" || value.length === 0) throw new Error(`missing_${name.toLowerCase()}`);
  return value;
}

function jsonDifferent(left, right) {
  return JSON.stringify(left ?? null) !== JSON.stringify(right ?? null);
}

function safeErrorCode(error) {
  const value = String(error?.message ?? "unknown");
  return /^[a-zA-Z0-9_-]{1,80}$/.test(value) ? value : "unexpected_error";
}

export const testing = { createServiceAssertion, parseServiceAccount, readConfig, databaseUrl, boundedPollInterval };
