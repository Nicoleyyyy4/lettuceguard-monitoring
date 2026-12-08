import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

// Do not pass deployment tokens, service-account paths or device passwords to
// emulators:exec, which can log its inherited environment in debug mode.
const root = fileURLToPath(new URL("../", import.meta.url));
const env = {};
const names = new Set(["PATH", "PATHEXT", "SYSTEMROOT", "WINDIR", "COMSPEC", "TEMP", "TMP", "LOCALAPPDATA", "APPDATA", "USERPROFILE", "USERNAME", "HOMEDRIVE", "HOMEPATH", "JAVA_HOME", "PROGRAMFILES", "PROGRAMFILES(X86)", "_JAVA_OPTIONS"]);
for (const [key, value] of Object.entries(process.env)) if (names.has(key.toUpperCase())) env[key] = value;
env.CI = "true";
env.FIREBASE_CLI_DISABLE_UPDATE_CHECK = "true";
env.XDG_CONFIG_HOME = path.join(root, "build", "isolated-firebase-config");
mkdirSync(env.XDG_CONFIG_HOME, { recursive: true });
const cli = process.env.FIREBASE_CLI_JS || path.join(process.env.APPDATA, "npm", "node_modules", "firebase-tools", "lib", "bin", "firebase.js");
if (!existsSync(cli)) throw new Error("Firebase CLI JS entry not found; set FIREBASE_CLI_JS to its installed file path.");
const binary = process.platform === "win32" ? "node.exe" : "node";
const node = path.join(root, "cloudflare", "node_modules", "node", "bin", binary);
const startedAt = new Date().toISOString();
const result = spawnSync(node, [cli, "emulators:exec", "--project", "demo-lettuceguard-regression", "--config", "firebase.emulator.json", "--only", "auth,database",
  "powershell -NoProfile -ExecutionPolicy Bypass -File test/run_secure_migration_tests.ps1"], { cwd: root, env, stdio: "inherit" });
if (result.error) throw result.error;
if (process.platform === "win32" && result.status === 0) {
  // Firebase CLI can report SIGINT shutdown before its Java child actually
  // exits on Windows. Stop only a leftover database emulator child of this
  // successful invocation, matching JAR/loopback port/creation window. Windows
  // may insert cmd.exe between the CLI and Java, so parent PID is insufficient.
  const endedAt = new Date().toISOString();
  const cleanupScript = `$from = [datetime]::Parse('${startedAt}').ToUniversalTime(); $to = [datetime]::Parse('${endedAt}').ToUniversalTime(); Get-CimInstance Win32_Process -Filter "Name='java.exe'" | Where-Object { $_.CommandLine -like '*firebase-database-emulator-*.jar*--host 127.0.0.1 --port 9035*' -and $_.CreationDate.ToUniversalTime() -ge $from -and $_.CreationDate.ToUniversalTime() -le $to } | ForEach-Object { Stop-Process -Id $_.ProcessId -ErrorAction Stop }`;
  const cleanup = spawnSync("powershell.exe", ["-NoProfile", "-Command", cleanupScript], { env, windowsHide: true, stdio: "inherit" });
  if (cleanup.error || cleanup.status !== 0) console.error("Emulator child cleanup needs local review; no unrelated process was targeted.");
}
process.exitCode = result.status ?? 1;
