import { hcCard } from "./hc/card";
import { discoverHc } from "./hc/discovery";
import { hcFiles } from "./hc/files";
import { hcHire } from "./hc/hire";
import { hcPreviews } from "./hc/preview";
import { hcPulls } from "./hc/pulls";
import { hcDesk, type HcTerminals } from "./hc/terminal";
import { dismissAgent } from "./ipc/dismiss";
import { hireDesk } from "./ipc/hire";
import { startIpc } from "./ipc/server";
import { voiceControl } from "./ipc/voices";
import { emptyWorld, reduce, type MachineRoster, type WorldEvent } from "./model";
import { seenFinishBody, seenFinishKey } from "./model/status";
import { worldSettings } from "./platform/config";
import { hcTarget } from "./platform/hc";
import { focusedTerminal } from "./terminal/focus";
import { speechEngine } from "./voice/engine";
import { voiceInstaller } from "./voice/install";
import { offline } from "./voice/stt";

// The bootstrap line belongs to the launcher's private pipe, not a terminal.
if (process.stdout.isTTY) process.exit(1);
const settings = await worldSettings().catch(() => null);
const engine = speechEngine();
const installer = voiceInstaller({ stop: engine.stop });
void engine.stopLeftovers();
void offline.stopLeftoversLocal();
// Only an exit event stops the engine, and a signal alone doesn't cause one.
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) process.on(signal, () => process.exit(1));

let voices: ReturnType<typeof voiceControl> | undefined;
const ipc = startIpc((send, signal, blocked, binary) => {
  let hc: HcTerminals | undefined;
  let world = emptyWorld();
  const terminal = focusedTerminal(hcDesk(() => hc), frame => {
    if (frame.type === "terminal.state") card.sync();
    send(frame);
  }, blocked, binary);
  const card = hcCard(() => hc, settings?.transcribe_via === "off" ? "off" : "offline", terminal,
    send, signal, () => world, binary, engine);
  const files = hcFiles(() => hc, terminal.focusedAgent, send, signal, binary, blocked);
  const boards = hcPulls(() => hc, send, signal);
  const agents = hcHire(() => hc, () => world);
  let speaks = engine.installed();
  const snapshot = () => send({ type: "world.snapshot", ...world });
  function publish(event: WorldEvent) {
    if (signal.aborted) return;
    const withVoice = (machine: MachineRoster) => ({ ...machine, voiceConfigured: card.enabled, speechInstalled: speaks });
    if (event.kind === "roster") event = { ...event, machine: withVoice(event.machine) };
    if (event.kind === "snapshot") event = { ...event, machines: event.machines.map(withVoice) };
    if (event.kind === "dismiss" && event.closed && terminal.focusedAgent(event.key)?.terminalId === event.terminalId) {
      terminal.lost(event.machineId, event.paneId);
    }
    const { model, patch } = reduce(world, event);
    world = model;
    if (event.kind === "snapshot") snapshot();
    else send({ type: "world.patch", ...patch });
    terminal(world);
    files.sync();
    boards.sync();
    card.sync();
  }
  function focus(key: string | null) {
    terminal(world, key);
    files.sync();
    card.focus(key);
  }
  function seen(key: string, raw: unknown) {
    const agent = world.agents[key], request = seenFinishBody(raw), finish = agent?.finish;
    if (!hc || !agent?.capabilities.seen || agent.attention !== "done" || !request || !finish || request.id !== finish.id
      || seenFinishKey(request) !== seenFinishKey(finish) || !hc.roster.terminalFor(agent)) return;
    publish({ kind: "seen", at: Math.floor(performance.now()), finishes: [finish] });
  }
  snapshot();
  // The engine can be installed or removed at any time, also by another World.
  function syncSpeech() {
    if (engine.installed() !== speaks) publish({ kind: "speech", at: Math.floor(performance.now()), enabled: speaks = !speaks });
  }
  const control = voices = voiceControl(installer, () => card.missing, frame => { syncSpeech(); send(frame); }, signal);
  control.sync();
  void discoverHc(() => {
    if (!settings) throw new Error("Invalid World config");
    return hcTarget(settings.ssh);
  }, signal, publish, state => send({ type: "link.state", state }), connection => {
    hc = connection;
    files.sync();
    if (!connection) boards.sync();
  }, () => {
    card.sync();
    boards.sync();
  });
  const clock = setInterval(() => {
    const at = Math.floor(performance.now());
    if (Object.values(world.agents).some(a => a.awayUntil !== undefined && a.awayUntil <= at)) publish({ kind: "tick", at });
    syncSpeech();
    control.sync();
  }, 1000);
  signal.addEventListener("abort", () => {
    clearInterval(clock);
    terminal.dispose();
  }, { once: true });
  return {
    snapshot, focus, seen, action: card.action, hire: hireDesk(agents, send, signal),
    dismiss: dismissAgent(agents.dismiss, send, signal, () => world, publish),
    preview: hcPreviews(() => hc, send, signal, () => world), pulls: boards.request, voices: control.action, files: files.request,
  };
});
process.stdout.write(`OVIS_WORLD_IPC 1 ${ipc.port} ${ipc.token}\n`);
await ipc.closed;
// A cancelled download deletes its files.
await Promise.all([voices?.idle(), offline.stopLocal()]);
process.exit(0);
