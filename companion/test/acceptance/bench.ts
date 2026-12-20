import assert from "node:assert/strict";
import { startFakeOvis } from "../fake-ovis";
import { checkFrames, type Trace } from "./frames";
import { desktop } from "./desktop";

const [preset, res, output, commit, kernel, framesArg = "600", gateArg = "gate"] = Bun.argv.slice(2) as [
  string, string, string, string, string, string?, string?,
];
assert(preset && res && output && commit && kernel, "Missing benchmark arguments");
const frameCount = Number(framesArg);
assert(Number.isInteger(frameCount) && frameCount > 0, `Invalid frame count: ${framesArg}`);
assert(gateArg === "gate" || gateArg === "no-gate", `Invalid gate mode: ${gateArg}`);
const timeoutMs = Math.max(180000, Math.ceil(frameCount / 600) * 180000);
const events: Trace[] = [];
const fake = await startFakeOvis("night-shift", { trace: (socket, frame) => events.push({ socket, frame }) });
let tick = 0;
const churn = setInterval(() => {
  fake.emit({ type: "pty-data", pane_id: "p1", data: `Survey ${++tick} complete\r\n` });
  if (tick % 10 === 0) fake.emit({ type: "pane-status", pane_id: "p2", agent_status: tick % 20 ? "working" : "done" });
}, 100);
try {
  let measured = 0;
  await desktop("bench", fake.url, timeoutMs, line => {
    if (line.startsWith("MEASURED ")) measured++;
  }, [preset, res, "all", output, commit, "desktop", kernel, "meridian", String(frameCount), gateArg]);
  assert.equal(measured, 6);
  assert.equal(checkFrames(events, false).length, 0);
  const attaches = fake.log.frames.filter(frame => frame.type === "attach");
  assert.deepEqual(attaches.map(frame => frame.pane_id), ["p1"]);
  assert(events.some(({ frame }) => frame.type === "pty-data" && frame.data.includes("Survey")));
} finally {
  clearInterval(churn);
  await fake.close();
}
