# ESP32 firmware compilation repair — 2026-12-01

Verification status: **COMPLETE - firmware repair and clean compilation
verified.** Physical upload and live Firebase telemetry remain PENDING and were
not performed. Manual Wi-Fi password rotation is required as described below.

## A. Verified root cause

The saved file at
`C:\Users\JohnL_HCK\Music\lettuceguard-monitoring\firmware\lettuce_guard_esp32\lettuce_guard_esp32.ino`
contained two unquoted, inline Wi-Fi values when inspected. It did **not** contain
the macro declarations described in the request. Private values are omitted.
Both corresponding `LG_WIFI_*` definitions in `secrets.local.h` were already
properly quoted. The broken assignments in the main sketch bypassed that valid
configuration, explaining the stray-character and undeclared-identifier errors.

The existing IDE-generated file at
`C:\Users\JohnL_HCK\AppData\Local\arduino\sketches\806341BD4D66166F588C34A598123306\sketch\lettuce_guard_esp32.ino.cpp`
also contained the invalid assignments. Its `#line` directive referenced the
same absolute sketch path, not another sketch. That artifact was modified at
2026-12-01 04:41:33 UTC; the saved sketch was modified later at
2026-12-01 05:22:01 UTC. Only one `.ino` exists in the firmware directory tree.

Initial sketch SHA-256:
`8B8BC7429E0B1B9BF2D6987E5461F8F270F03B72165CA8ECF990E68CE05E97AF`.
Existing IDE generated-C++ SHA-256:
`1E5143FC69ED0B8626A28A1CB2B990F4D635761A65D6A1523C21BE0E87EE504A`.

**VS Code local history verifies the regression that explains the earlier
successful source check.** These revisions are for the exact same sketch:

| Revision time, 2026-12-01 Asia/Manila | Stored Wi-Fi declarations | SHA-256 |
|---|---|---|
| 12:35:55 PM | Correct macro assignments | `0D0F40A9F79747E08144590360238628A5D64EED99FEB485F2BA02825FF84FBC` |
| 12:37:53 PM | Invalid unquoted values | `6C956F85B4FE3E5DAB06747D23364623ABD69A37618C2B2F42F765C3210D1997` |
| 1:22:01 PM | Invalid unquoted values | `8B8BC7429E0B1B9BF2D6987E5461F8F270F03B72165CA8ECF990E68CE05E97AF` |

The last history hash exactly matches the saved file found at investigation
start. The corrected sketch now exactly matches the earlier correct 12:35:55
revision. Thus corrected content existed and was subsequently replaced by
invalid content; the 12:41:33 PM generated C++ reflects the intervening invalid
revision. This is a saved-source regression, not evidence that Arduino cached
invalid declarations over a correctly saved source.

The history has no action/source label identifying whether an undo, paste,
editor save, or another process caused the change; that specific actor remains
unverified. The successful-build checks below compare all source/header hashes
and timestamps before and after compilation. Old artifacts were left untouched
and excluded by a unique build directory and `--clean`.

A separate CLI configuration mismatch was verified: standalone CLI configuration
was empty and listed no installed user libraries. Arduino IDE's
`C:\Users\JohnL_HCK\.arduinoIDE\arduino-cli.yaml` points to the existing
`C:\Users\JohnL_HCK\OneDrive\Documents\Arduino` sketchbook, which contains
all required libraries. The script explicitly uses that configuration.

The initial sketch was valid UTF-8 with a BOM and no NUL bytes. The BOM was
removed for consistency; it was not the cause of the invalid C++ assignments.

## B. Files changed in this repair

| File | Purpose |
|---|---|
| `firmware/lettuce_guard_esp32/lettuce_guard_esp32.ino` | Restore the two macro assignments; remove BOM and one trailing blank line. |
| `firmware/lettuce_guard_esp32/device_config.h` | Require local configuration for owner builds; retain explicit `LG_COMPILE_ONLY` review mode; check all six required macros. |
| `firmware/lettuce_guard_esp32/secrets.example.h` | Remove provisioned values from the public template; all six strings are empty. |
| `tools/build-esp32-firmware.ps1` | Add validated, isolated clean builds, redacted output, source/artifact checks, and exit-code propagation. |
| `docs/ESP32_FIRMWARE_BUILD.md` | Document build prerequisites, invocation, private artifacts, verification, and manual upload. |
| `docs/ESP32_FIRMWARE_COMPILATION_REPORT.md` | Record investigation evidence, actual results, and remaining hardware checks. |

`secrets.local.h`, `secure_telemetry.cpp`, and `secure_telemetry.h` were not
modified. `.gitignore` already ignored the local secrets file and was not changed
by this task. Existing unrelated working-tree changes were preserved.

## C. Repairs and reproducible build behavior

The main sketch now uses exactly:

```cpp
const char* WIFI_SSID = LG_WIFI_SSID;
const char* WIFI_PASSWORD = LG_WIFI_PASSWORD;
```

All six required local macros are defined exactly once as nonempty, properly
escaped C++ string literals. Their values were preserved. Production builds
require the ignored local header; only an explicitly defined `LG_COMPILE_ONLY`
selects the empty example. Missing required macro names cause a clear compile
error without displaying their values.

The build script resolves the project from its own path and checks required
files, duplicate sketches, conflicting Wi-Fi declarations/macros, credential
syntax, Git ignore/tracking state, core version, and libraries. It creates a new
user-local `LettuceGuardBuild_<guid>` directory, performs a write/read/delete
probe, and sets only process-scoped `TEMP` and `TMP`, restored in `finally`.
Each compilation uses an absolute sketch path, unique build path, `--clean`,
`esp32:esp32:esp32:UploadSpeed=115200`, and two compiler jobs.

The first build attempt was interrupted after new diagnostic shells repeatedly
failed to start (`wait for runner spawn_ready`). The running session had
generated corrected C++ and object files but had not produced an application
binary. After interruption, diagnostic shells worked again. Compiler jobs are
now limited to two to reduce resource pressure; memory exhaustion was not
directly measured and is not claimed as proven. The subsequent build uses a
different fresh directory.

No execution policy, Defender setting, persistent environment variable, Arduino
core installation, production rule, backend service, or deployment setting was
changed.

## D. Compilation results

The reusable script and Arduino CLI both exited **0**. The successful clean
build completed on **2026-12-01 at 2:21:31 PM Asia/Manila** using Arduino CLI
1.5.1, ESP32 core 3.3.12, and FQBN
`esp32:esp32:esp32:UploadSpeed=115200`.

Actual compiler output:

```text
Sketch uses 1129312 bytes (86%) of program storage space. Maximum is 1310720 bytes.
Global variables use 49144 bytes (14%) of dynamic memory, leaving 278536 bytes for local variables. Maximum is 327680 bytes.
Compilation exit code: 0
```

Both fit the configured board: 181,408 bytes of program storage remain, and the
compiler reports 278,536 bytes available beyond static globals. Runtime heap and
task-stack usage were not measured.

Successful build directory:

```text
C:\Users\JohnL_HCK\AppData\Local\LettuceGuardBuild_a4970da2017548f885bf71d46b982863\firmware_build
```

Verified application binary:

```text
C:\Users\JohnL_HCK\AppData\Local\LettuceGuardBuild_a4970da2017548f885bf71d46b982863\firmware_build\lettuce_guard_esp32.ino.bin
```

- Binary size: **1,129,456 bytes**, including image-format overhead.
- Binary modification time: **2026-12-01, 2:21:14 PM Asia/Manila**, after this build started.
- Binary SHA-256: `FB29E85D7B60D6F5BCFD27FA632282046652DF7D30A5ACBF10EFF8BC0553ECAA`.
- Generated C++ SHA-256: `784DCF687F1444CC221F5B507CF2D7EDBA3EC1E528CEC58BE784FF27E06ED417`.
- Original sketch SHA-256 before and after compilation: `0D0F40A9F79747E08144590360238628A5D64EED99FEB485F2BA02825FF84FBC`.
- Sketch modification time before and after: `2026-12-01T05:34:32.6477590Z`.
- Every original source/header hash and modification time remained unchanged.
- Generated C++ references the correct absolute sketch, contains the corrected
  declarations, and preserves executable bodies; copied header/source contents match.
- Both application object files exist. Their dependency records include
  `secrets.local.h` and exclude `secrets.example.h`.
- All six configured values were located in the application binary using
  value-free boolean checks, confirming local macro expansion. Keep this binary private.
- The redacted build log contains no compiler errors or temporary DLL extraction errors.
- Independent artifact checks matched the successful build manifest's binary hash.

Evidence in the parent of the successful build directory: `build.log`,
`source-before.json`, `source-after.json`, and `build-result.json`. Additional
value-free regression, editor-history, and artifact evidence is in the ignored
project `.buildlog/esp32-*.json` files.

Installed required libraries used: DHT sensor library 1.4.7, Adafruit Unified
Sensor 1.1.15, OneWire 2.3.8, DallasTemperature 4.0.6, ArduinoJson 7.4.3.

## E. Hardware and application behavior preservation

| Hardware | Preserved GPIO |
|---|---:|
| DHT22 | 4 |
| DS18B20 | 15 |
| pH ADC | 34 |
| TDS ADC | 35 |
| Ultrasonic trigger | 5 |
| Ultrasonic echo | 18 |
| Pump relay | 26 |

All source from the pin definitions through the final measurement helper is
unchanged except final-file whitespace. The existing hash-based hardware test
passes without changing the test or its expected hashes. Its initial failure
was solely an extra final blank line; normalizing to one final newline restored
the existing expected helper-function hash.

Preserved: active-high relay polarity, initial OFF state, 23 C pump start and
22 C stop hysteresis, 25% minimum water level, sensor-failure shutdown, offline
local control, 30 cm reservoir depth, pH calibration (1.65 V / 0.18 slope), ADC
averaging, pH and TDS temperature compensation, TDS polynomial, ultrasonic
conversion and timeout, sensor validation, all measurement fields, 3,000 ms
sampling, and 300,000 ms history interval.

Firebase project `lettuceguard-bd1f4`, device `lettuceguard_node_01`, current and
history database paths, verified TLS, password authentication, volatile token
refresh, expected-UID verification, bounded queues/retries, and the separate
core-0 network task remain unchanged. These are source/compilation checks;
physical operation and successful production authentication require live tests.

## F. Credential and security verification

The local secrets file remains ignored and untracked. Its SHA-256 and timestamp
were unchanged by this repair. The example previously duplicated all six local
values; those values were cleared from the example and remain only in the
private local configuration among the changed firmware files.

Credential values must not be committed or shared. Old source copies, generated
headers, previous terminal diagnostics, Git history, object files, ELF files,
and provisioned firmware binaries can retain credential material. Old caches
and Git history were not deleted or rewritten. Keep both interrupted and
successful build directories private; redacted logs do not make the complete
build directory safe to publish.

Manual security follow-up: **rotate the Wi-Fi password**. The initial diagnostic
source read included the pre-existing Wi-Fi literals in tool output; subsequent
checks used value-free summaries and the build script redacts diagnostics.
Rotate the Firebase device-auth password as well if the previously populated
example or other source copies were shared. Update only `secrets.local.h` and
rebuild after rotation. No credential rotation or live credential-validity test
was performed. The API key and UID are identifiers; review any exposed API key's
restrictions rather than treating a UID change as password rotation.

## G. Verification checklist

| Task | Status | Evidence or limitation |
|---|---|---|
| Source path verification | PASSED | Absolute sketch path and existing generated `#line` reference agree; one sketch. |
| Wi-Fi configuration repair | PASSED | Macro-based declarations restored; six valid local string macros. |
| Stale build artifact resolution | PASSED | Unique clean build directory; old artifacts excluded. |
| Temporary directory permissions | PASSED | New directory write/read/delete probe. |
| Arduino dependencies | PASSED | Installed core 3.3.12 and five required libraries found through IDE config. |
| Secure Firebase configuration | PASSED | Authentication/TLS/UID verification and paths preserved in source. |
| Hardware configuration preservation | PASSED | Existing region-hash test and pre-task body comparison. |
| Build-script validation | PASSED | Eight isolated negative checks reject invalid inputs without printing values. |
| Generated C++ / header verification | PASSED | Absolute path, corrected declarations, executable bodies, and copied contents verified. |
| Macro expansion / include selection | PASSED | Both dependency records load local secrets; six configured values found in binary without displaying them. |
| Temporary DLL extraction | PASSED | No extraction/permission error in successful compilation. |
| Credential literals in changed files | PASSED | No local credential string literal found in the six changed files. |
| Final compilation | PASSED | CLI and script exit 0; flash 1,129,312 bytes, static RAM 49,144 bytes. |
| Firmware binary generation | PASSED | Fresh 1,129,456-byte binary exists and matches recorded SHA-256. |
| Physical ESP32 upload | PENDING | Explicitly excluded from this task; no COM4 upload performed. |
| Firebase live telemetry verification | PENDING | Requires a separately authorized device session. |
| Credential rotation | PENDING | Rotate Wi-Fi password after initial tool-log exposure; review shared Firebase credential copies. |

The eight isolated script checks covered unquoted credentials, a missing macro,
a duplicate macro, an invalid C++ escape, an invalid Wi-Fi assignment, duplicate
Wi-Fi assignments, an extra sketch, and a missing header. Each returned nonzero
without displaying the synthetic test values. The tests used ignored fixtures;
the real local secrets file was untouched.

## H. Build and next action

```powershell
powershell.exe -NoProfile -File .\tools\build-esp32-firmware.ps1
```

The following command uses the **verified successful** build directory, COM4,
and 115200 baud. **It was not executed.** Run only when you explicitly decide
to upload:

```powershell
$BuildPath = 'C:\Users\JohnL_HCK\AppData\Local\LettuceGuardBuild_a4970da2017548f885bf71d46b982863\firmware_build'
$SketchPath = 'C:\Users\JohnL_HCK\Music\lettuceguard-monitoring\firmware\lettuce_guard_esp32'
& 'C:\Program Files\Arduino IDE\resources\app\lib\backend\resources\arduino-cli.exe' `
  --config-file "$env:USERPROFILE\.arduinoIDE\arduino-cli.yaml" `
  upload --fqbn 'esp32:esp32:esp32:UploadSpeed=115200' `
  --port COM4 --input-dir $BuildPath $SketchPath
```

After rotating credentials, update the ignored local header and rebuild first;
use that newly successful directory instead of the pre-rotation build above.
Compilation alone does not verify ESP32 flashing or live telemetry.
