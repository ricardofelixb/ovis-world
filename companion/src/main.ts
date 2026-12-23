import { configuredHost, configuredVoice } from "./ovis/connect";
import { deskCard } from "./ipc/card";
import { dismissAgent } from "./ipc/dismiss";
import { hireDesk } from "./ipc/hire";
import { startIpc } from "./ipc/server";
import { usageReader } from "./ipc/usage";
import { emptyWorld, reduce, type OvisEvent } from "./model";
import { discover } from "./ovis/discovery";
import { deskActivity } from "./ovis/activity";
import { deskPreviews } from "./ovis/preview";
import { pullBoards } from "./ovis/pulls";
import { focusReceipts } from "./ovis/seen";
import { focusedTerminal } from "./terminal/focus";

// The bootstrap line belongs to the launcher's private pipe, not a terminal.
if (process.stdout.isTTY) process.exit(1);
const config = await configuredHost().catch(() => null);
const voice = await configuredVoice(config).catch(() => ({ via: "off" as const }));
let card: ReturnType<typeof deskCard> | undefined;
let hire: ReturnType<typeof hireDesk> | undefined;
let dismiss: ReturnType<typeof dismissAgent> | undefined;
let usage: ReturnType<typeof usageReader> | undefined;
let pulls: ReturnType<typeof pullBoards> | undefined;
const seen = config && focusReceipts(config);
let world = emptyWorld();
let focusedKey: string | null = null;
let preview: ReturnType<typeof deskPreviews> | undefined;
let terminal: ReturnType<typeof focusedTerminal> | undefined;
const ipc = startIpc((send, signal, blocked, binary) => {
  if (config) terminal = focusedTerminal(config, frame => {
    if (frame.type === "terminal.state") card?.sync();
    send(frame);
  }, blocked, binary);
  if (config) preview = deskPreviews(config, send, signal, () => world);
  const activity = config && deskActivity(config, send, signal, () => world, key => preview?.notify(key));
  hire = hireDesk(config, send, signal, () => world);
  usage = usageReader(config, send, signal);
  if (config) pulls = pullBoards(config, send, signal, () => world);
  const snapshot = () => send({ type: "world.snapshot", ...world });
  function publish(event: OvisEvent) {
    if (signal.aborted) return;
    if (event.kind === "roster") event.machine.voiceConfigured = card?.enabled;
    if (event.kind === "snapshot") for (const machine of event.machines) machine.voiceConfigured = card?.enabled;
    const { model, patch } = reduce(world, event);
    world = model;
    if (event.kind === "snapshot") snapshot();
    else send({ type: "world.patch", ...patch });
    terminal?.(world);
    card?.sync();
    activity?.();
  }
  dismiss = dismissAgent(config, send, signal, () => world, publish);
  if (config && terminal) card = deskCard(config, voice, terminal, send, signal, () => world, publish, binary);
  snapshot();
  void discover(signal, publish, state => send({ type: "link.state", state }), undefined, config, terminal?.lost);
  const clock = setInterval(() => {
    const at = Math.floor(performance.now());
    if (Object.values(world.agents).some(a => a.awayUntil !== undefined && a.awayUntil <= at)) publish({ kind: "tick", at });
  }, 1000);
  signal.addEventListener("abort", () => {
    clearInterval(clock);
    terminal?.dispose();
  }, { once: true });
  return snapshot;
}, key => {
  focusedKey = key;
  terminal?.(world, key);
  card?.focus(key);
}, (key, finish) => seen?.(focusedKey ? terminal?.focusedAgent(key) : (world.needsSnapshot ? undefined : world.agents[key]), finish), msg => card?.action(msg), msg => hire?.(msg), msg => dismiss?.(msg),
msg => void preview?.(msg), msg => void usage?.(msg), msg => pulls?.(msg));
process.stdout.write(`OVIS_WORLD_IPC 1 ${ipc.port} ${ipc.token}\n`);
await ipc.closed;
process.exit(0);
