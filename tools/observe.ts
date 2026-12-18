// Explicit live exercise only. Never focus a pane or save identity digests.
import { createOvisClient } from "../companion/vendor/ovis/packages/sdk/index";
import { configuredHost } from "../companion/src/ovis/connect";
import { desktop } from "../companion/test/acceptance/desktop";
import assert from "node:assert/strict";

const salt = crypto.randomUUID();
const digest = (id: string) => new Bun.CryptoHasher("sha256").update(salt + id).digest("hex");
function count(machines: string[], rows: string[], blocked: number) {
  // A shared seen receipt changes done to idle. Compare attention, not the
  // client's unread badge: both states are at rest.
  const attention = rows.map(row => row.replace(/:(idle|done)$/, ":rest")).sort();
  const working = rows.filter(row => row.endsWith(":working")).length;
  return { identity: [machines.sort(), rows.map(row => row.split(":")[0]).sort()], attention,
    counts: [machines.length, rows.length, working, blocked] };
}
const sdk = createOvisClient({ ...await configuredHost(), fapMode: "read" });
async function independent() {
  const signal = AbortSignal.timeout(10000);
  const machines = (await sdk.machines.list({ signal })).machines.filter(m => m.state === "connected");
  const rows = (await Promise.all(machines.map(async m => (await sdk.machine(m.id).sessions.list({ signal }))
    .map(row => digest(`${m.id}:${row.paneId}:${row.terminalId}`) + ":" + row.status)))).flat();
  return count(machines.map(m => digest(m.id)), rows, rows.filter(row => row.endsWith(":blocked")).length);
}

type Reading = ReturnType<typeof count>;
const duration = 1800000;
let last: Reading | undefined, start = 0, next = 0, pending = false, matches = 0, misses = 0, consecutive = 0, failed = false;
let read: Promise<void> | undefined;
async function compare(dir: string) {
  pending = true;
  const elapsed = Math.round(performance.now() - start);
  try {
    const before = last!;
    const other = await independent();
    const current = last;
    for (let i = 0; last === current && i < 30; i++) await Bun.sleep(100);
    if (last === current) throw Error();
    const after = last!;
    const equal = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);
    const identity = [before, after].some(w => equal(w.identity, other.identity));
    const match = [before, after].some(w => equal(w, other));
    console.log(JSON.stringify({ elapsed, before: before.counts, sdk: other.counts, after: after.counts, identity, match }));
    if (match) { matches++; consecutive = 0; }
    else { misses++; consecutive++; }
  } catch {
    console.log(JSON.stringify({ elapsed, readFailed: true }));
    misses++; consecutive++;
  }
  if (consecutive >= 7) failed = true;
  if (elapsed >= duration && (!consecutive || failed)) {
    await Bun.write(`${dir}/stop`, "");
    return;
  }
  next = consecutive ? performance.now() + 4000 : start + (Math.floor(elapsed / 30000) + 1) * 30000;
  pending = false;
}
try {
  await desktop("observe", null, duration + 120000, (line, _pid, _child, dir) => {
    if (!line.startsWith("WORLD ")) return;
    last = count(...JSON.parse(line.slice(6)) as [string[], string[], number]);
    if (!start) start = performance.now();
    if (!pending && performance.now() >= next) read = compare(dir);
  }, [], { RUN_SALT: salt });
  await read;
  console.log(JSON.stringify({ matches, misses, failed }));
  assert(!failed && !consecutive && matches >= 60 && performance.now() - start >= duration);
} finally {
  await sdk.close();
}
