import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
const root = new URL("../", import.meta.url);
const binary = process.platform === "win32" ? "node.exe" : "node";
const result = spawnSync(fileURLToPath(new URL(`node_modules/node/bin/${binary}`, root)), process.argv.slice(2), {
  cwd: fileURLToPath(root), stdio: "inherit", env: process.env,
});
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;
