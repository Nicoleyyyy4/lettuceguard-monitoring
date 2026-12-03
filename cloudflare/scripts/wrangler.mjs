// Use the project-local supported Node, without changing the machine's Node.
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const root = new URL("../", import.meta.url);
const node = fileURLToPath(new URL("node_modules/node/bin/node.exe", root));
const cli = fileURLToPath(new URL("node_modules/wrangler/bin/wrangler.js", root));
const result = spawnSync(process.platform === "win32" ? node : fileURLToPath(new URL("node_modules/node/bin/node", root)),
  [cli, ...process.argv.slice(2)], {
    cwd: fileURLToPath(root),
    env: { ...process.env, WRANGLER_SEND_METRICS: "false" },
    stdio: "inherit",
  });
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;
