# ESP32 firmware builds on Windows

From PowerShell in the project directory:

```powershell
powershell.exe -NoProfile -File .\tools\build-esp32-firmware.ps1
```

The script resolves the sketch relative to itself, so it also works when invoked
by absolute path from another directory. It compiles only; it never uploads.
It requires Arduino CLI, the installed `esp32:esp32` core **3.3.12**, and these
libraries: DHT sensor library, Adafruit Unified Sensor, OneWire,
DallasTemperature, and ArduinoJson. It uses the IDE's existing
`$env:USERPROFILE\.arduinoIDE\arduino-cli.yaml` when available so CLI builds use
the same sketchbook and libraries as Arduino IDE. Nothing is reinstalled.

Override paths when necessary:

```powershell
powershell.exe -NoProfile -File .\tools\build-esp32-firmware.ps1 `
  -ArduinoCLI 'C:\Program Files\Arduino IDE\resources\app\lib\backend\resources\arduino-cli.exe' `
  -ArduinoConfigFile "$env:USERPROFILE\.arduinoIDE\arduino-cli.yaml" `
  -TemporaryRoot $env:LOCALAPPDATA
```

Each run creates a unique `LettuceGuardBuild_<guid>` directory, tests writing and
reading it, sets process-scoped `TEMP` and `TMP`, and runs:

```text
arduino-cli compile --clean --jobs 2 --fqbn esp32:esp32:esp32:UploadSpeed=115200 --build-path <fresh-directory> <absolute-sketch-path>
```

The script limits compilation to two jobs to keep Windows responsive; use
`-Jobs 1` through `-Jobs 8` to override this explicitly.
The previous environment variables are restored in `finally`. No existing cache
or build directory is deleted or reused. `--clean` tells this installed CLI not
to use cached builds. The script returns a nonzero exit code for validation,
compilation, or artifact verification failures.

Provision `firmware/lettuce_guard_esp32/secrets.local.h` locally using the empty
`secrets.example.h` template. Keep all six `LG_` credential macros as nonempty,
properly escaped double-quoted C++ strings. The owner build requires the local
file; `LG_COMPILE_ONLY` is reserved for explicitly unprovisioned review builds.
The main sketch must use:

```cpp
const char* WIFI_SSID = LG_WIFI_SSID;
const char* WIFI_PASSWORD = LG_WIFI_PASSWORD;
```

Preflight checks reject missing/duplicate sketch files, malformed credentials,
conflicting Wi-Fi definitions/macros, and tracked or unignored local secrets.
Credential values are never intentionally printed. Build output is redacted
before display and storage. Save editor buffers before building; the compiler
uses disk files. Source hashes and modification times must remain unchanged
throughout compilation or the script rejects the artifacts.

The result directory contains:

- `build.log`: redacted compiler output, including flash/RAM usage.
- `source-before.json` / `source-after.json`: source paths, hashes, and timestamps.
- `build-result.json`: created only after successful compilation and artifact checks.
- `firmware_build/sketch/lettuce_guard_esp32.ino.cpp`: generated C++ checked for
  the absolute original path, corrected Wi-Fi declarations, and unchanged executable bodies.
- `firmware_build/lettuce_guard_esp32.ino.bin`: the fresh firmware application binary.
- The matching bootloader, partition table, ELF, and other Arduino build artifacts.

All copied source/header hashes are compared to the originals. Binary existence,
size, modification time, and SHA-256 are verified. **Keep the entire provisioned
build directory private:** copied headers, object files, ELF files and firmware
binaries can contain credentials even when terminal output is redacted. Keep
build artifacts outside Git. Do not distribute the firmware as a public artifact.

Run the existing hardware preservation check separately:

```powershell
node --test test/firmware_protection_test.mjs
```

After reviewing a successful build and explicitly deciding to flash the device,
use the exact `BuildPath` printed by the script:

```powershell
$BuildPath = '<successful build-result.json BuildPath>'
& 'C:\Program Files\Arduino IDE\resources\app\lib\backend\resources\arduino-cli.exe' `
  --config-file "$env:USERPROFILE\.arduinoIDE\arduino-cli.yaml" `
  upload --fqbn 'esp32:esp32:esp32:UploadSpeed=115200' `
  --port COM4 --input-dir $BuildPath `
  'C:\Users\JohnL_HCK\Music\lettuceguard-monitoring\firmware\lettuce_guard_esp32'
```

Compilation does not verify wiring, sensors, relay behavior, Wi-Fi connectivity,
Firebase sign-in, published database rules, or live telemetry. Those checks
require a separately authorized hardware session.

For staged Wi-Fi/DHCP/DNS/NTP/Firebase diagnostics, serial interpretation and
the native connectivity policy regression suite, see
[ESP32 connectivity diagnostics](ESP32_CONNECTIVITY_DIAGNOSTICS.md).
