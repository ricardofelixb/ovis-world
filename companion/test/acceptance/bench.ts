import assert from "node:assert/strict";
import { deskRow, fakeDesk } from "../fake-hc/desk";
import { desktop } from "./desktop";

const [preset, res, output, commit, kernel, framesArg = "600", gateArg = "gate", paths = "all", world = "meridian"] = Bun.argv.slice(2) as [
  string, string, string, string, string, string?, string?, string?, string?,
];
assert(preset && res && output && commit && kernel, "Missing benchmark arguments");
const frameCount = Number(framesArg);
assert(Number.isInteger(frameCount) && frameCount > 0, `Invalid frame count: ${framesArg}`);
assert(gateArg === "gate" || gateArg === "no-gate", `Invalid gate mode: ${gateArg}`);
const timeoutMs = Math.max(180000, Math.ceil(frameCount / 600) * 180000);
const fake = await fakeDesk([deskRow("p1"), deskRow("p2")]);
let tick = 0;
const churn = setInterval(() => {
  fake.output(`Survey ${++tick} complete\r\n`);
  if (tick % 10 === 0) fake.status("p2", tick % 20 ? "working" : "done");
}, 100);
try {
  let measured = 0;
  await desktop("bench", fake.path, timeoutMs, line => {
    if (line.startsWith("MEASURED ")) measured++;
  }, [preset, res, paths, output, commit, "desktop", kernel, world, String(frameCount), gateArg]);
  assert.equal(measured, paths === "all" ? 8 : paths.split(",").length);
  // The other paths never open a terminal, so there is no stream to check.
  if (/all|orbit|desk-focus|pan/.test(paths)) {
    const attaches = fake.calls.filter(call => call.method === "terminal.attach");
    assert(attaches.length && attaches.every(({ params }) => {
      const attach = params as { terminal: string; observe: boolean };
      return attach.terminal === "p1" && attach.observe;
    }));
    assert.equal(fake.writes.length, 0);
  }
} finally {
  clearInterval(churn);
  await fake.close();
}
