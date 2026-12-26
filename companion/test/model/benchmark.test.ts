import { expect, test } from "bun:test";
import { reduce, type OvisEvent } from "../../src/model";
import { replay } from "./replay";

test("1,000 night-shift pane status changes take under 20 ms", async () => {
  const [initial] = await replay("night-shift");
  const events = Array.from({ length: 1000 }, (_, at): OvisEvent => ({
    kind: "frame", at, machineId: "local",
    frame: { type: "pane-status", pane_id: "p2", agent_status: at % 2 ? "working" : "idle" },
  }));
  function run() {
    let model = initial!;
    const start = process.cpuUsage();
    for (const event of events) model = reduce(model, event).model;
    const { user, system } = process.cpuUsage(start);
    const ms = (user + system) / 1000;
    expect(model.rev).toBe(initial!.rev + events.length);
    return ms;
  }
  run(); // warm up the reducer
  const ms = [run(), run(), run()].sort((a, b) => a - b)[1]!;
  console.log(`1,000 events: ${ms.toFixed(2)} ms CPU median`);
  expect(ms).toBeLessThan(20);
});
