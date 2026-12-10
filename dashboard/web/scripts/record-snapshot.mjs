// Record a snapshot of the live OpsDeck API for snapshot mode (plan.md 5.9).
// Usage: OPSDECK_API_URL=https://xxxx.lambda-url.ap-south-1.on.aws npm run snapshot
// Writes public/snapshots/<date>/*.json and points public/snapshots/index.json at it.
import { mkdir, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const api = (process.env.OPSDECK_API_URL ?? "").replace(/\/$/, "");
if (!api) {
  console.error("Set OPSDECK_API_URL to the OpsDeck function URL (terraform output api_url in infra/envs/shared).");
  process.exit(1);
}

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "public", "snapshots");
const stamp = new Date().toISOString().slice(0, 10);
const outDir = join(root, stamp);
await mkdir(outDir, { recursive: true });

const views = [["releases", "/api/releases"], ["cost", "/api/cost"]];
for (const env of ["dev", "staging", "prod"]) {
  views.push([`topology-${env}`, `/api/topology?env=${env}`], [`deployments-${env}`, `/api/deployments?env=${env}`], [`scaling-${env}`, `/api/scaling?env=${env}`]);
}

let saved = 0;
for (const [name, path] of views) {
  const res = await fetch(api + path);
  if (!res.ok) {
    console.warn(`skip ${name}: HTTP ${res.status}`);
    continue;
  }
  await writeFile(join(outDir, `${name}.json`), JSON.stringify(await res.json(), null, 1) + "\n");
  saved++;
  console.log(`saved ${name}`);
}

if (saved === 0) {
  console.error("Nothing recorded; index.json left unchanged.");
  process.exit(1);
}
await writeFile(
  join(root, "index.json"),
  JSON.stringify({ dir: stamp, kind: "recorded", recordedAt: new Date().toISOString(), note: `Recorded from the live API on ${stamp}.` }, null, 1) + "\n",
);
console.log(`Snapshot ${stamp}: ${saved}/${views.length} views. Commit public/snapshots to publish it.`);
