#pragma once

// Only bounded, nonblocking queue copies run in the sensor/pump task.
// The network task owns Wi-Fi retries, clock verification, diagnostics and HTTPS.
void startSecureTelemetry();
void queueSecureTelemetry(const char* payload, bool history);
