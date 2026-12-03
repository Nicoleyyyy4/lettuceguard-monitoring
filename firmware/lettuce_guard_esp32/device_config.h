#pragma once
// Explicit review builds use empty configuration. Owner builds must load the
// ignored local file; never silently build an unprovisioned production image.
#if defined(LG_COMPILE_ONLY)
#define LG_CONFIG_IS_LOCAL 0
#include "secrets.example.h"
#elif __has_include("secrets.local.h")
#define LG_CONFIG_IS_LOCAL 1
#include "secrets.local.h"
#else
#error "Missing secrets.local.h: copy secrets.example.h and provision locally."
#endif

#if !defined(LG_WIFI_SSID) || !defined(LG_WIFI_PASSWORD) || \
    !defined(LG_FIREBASE_API_KEY) || !defined(LG_DEVICE_EMAIL) || \
    !defined(LG_DEVICE_PASSWORD) || !defined(LG_DEVICE_EXPECTED_UID)
#error "Device configuration is missing a required LG_ credential macro."
#endif
