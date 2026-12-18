import { startIpc } from "./ipc/server";
import { emptyWorld, reduce, type OvisEvent } from "./model";
import { discover } from "./ovis/discovery";
import { configuredHost } from "./ovis/connect";
import { focusReceipts } from "./ovis/seen";
import { focusedTerminal } from "./terminal/focus";

// The bootstrap line belongs to the launcher's private pipe, not a terminal.
if (process.stdout.isTTY) process.exit(1);
const config = await configuredHost().catch(() => null);
const seen = config && focusReceipts(config);
let world = emptyWorld();
let terminal: ReturnType<typeof focusedTerminal> | undefined;
const ipc = startIpc((send, signal, blocked) => {
  if (config) terminal = focusedTerminal(config, send, blocked);
  const snapshot = () => send({ type: "world.snapshot", ...world });
  function publish(event: OvisEvent) {
    if (signal.aborted) return;
    const { model, patch } = reduce(world, event);
    world = model;
    if (event.kind === "snapshot") snapshot();
    else send({ type: "world.patch", ...patch });
    terminal?.(world);
  }
  snapshot();
  void discover(signal, publish, state => send({ type: "link.state", state }), undefined, config);
  const clock = setInterval(() => {
    const at = Math.floor(performance.now());
    if (Object.values(world.agents).some(a => a.awayUntil !== undefined && a.awayUntil <= at)) publish({ kind: "tick", at });
  }, 1000);
  signal.addEventListener("abort", () => {
    clearInterval(clock);
    terminal?.(world, null);
  }, { once: true });
  return snapshot;
}, key => terminal?.(world, key), (key, finish) => seen?.(world.agents[key], finish));
process.stdout.write(`OVIS_WORLD_IPC 1 ${ipc.port} ${ipc.token}\n`);
await ipc.closed;
process.exit(0);
