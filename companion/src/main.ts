import { notebook } from "./ovis/extensions/notes";
import { configuredHost, configuredVoice } from "./ovis/connect";
import { deskCard } from "./ipc/card";
import { dismissAgent } from "./ipc/dismiss";
import { hireDesk } from "./ipc/hire";
import { startIpc, type DeskAction } from "./ipc/server";
import { usageReader } from "./ipc/usage";
import { voiceControl } from "./ipc/voices";
import { emptyWorld, reduce, type MachineRoster, type OvisEvent } from "./model";
import { seenFinishBody, seenFinishKey } from "./model/status";
import { discover } from "./ovis/discovery";
import { hcCard } from "./hc/card";
import { discoverHc } from "./hc/discovery";
import { hcFiles } from "./hc/files";
import { hcHire } from "./hc/hire";
import { hcPreviews } from "./hc/preview";
import { hcPulls } from "./hc/pulls";
import { hcDesk, type HcTerminals } from "./hc/terminal";
import { ovisDesk } from "./ovis/desk";
import { ovisDismiss } from "./ovis/dismiss";
import { ovisHire } from "./ovis/hire";
import { worldSettings } from "./platform/config";
import { hcTarget } from "./platform/hc";
import { deskActivity } from "./ovis/activity";
import { fileReader } from "./ovis/files";
import { deskPreviews } from "./ovis/preview";
import { pullBoards } from "./ovis/pulls";
import { focusReceipts } from "./ovis/seen";
import { focusedTerminal } from "./terminal/focus";
import { speechEngine } from "./voice/engine";
import { voiceInstaller } from "./voice/install";
import { voicePreview } from "./voice/reply";
import { offline } from "./voice/stt";

// The bootstrap line belongs to the launcher's private pipe, not a terminal.
if (process.stdout.isTTY) process.exit(1);
const settings = await worldSettings().catch(() => null);
const useOvis = settings?.url !== undefined;
const config = settings && useOvis ? await configuredHost(undefined, settings).catch(() => null) : null;
const voice = useOvis ? await configuredVoice(config).catch(() => ({ via: "off" as const }))
  : { via: settings?.transcribe_via === "off" ? "off" as const : "offline" as const };
const engine = speechEngine();
const installer = voiceInstaller({ stop: engine.stop });
void engine.stopLeftovers();
void offline.stopLeftoversLocal();
// Only an exit event stops the engine, and a signal alone doesn't cause one.
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) process.on(signal, () => process.exit(1));
let card: ReturnType<typeof hcCard> | ReturnType<typeof deskCard> | undefined;
let deskAction: ((msg: DeskAction) => void) | undefined;
let hire: ReturnType<typeof hireDesk> | undefined;
let dismiss: ReturnType<typeof dismissAgent> | undefined;
let usage: ReturnType<typeof usageReader> | undefined;
let pulls: ReturnType<typeof pullBoards> | undefined;
let notes: ReturnType<typeof notebook> | undefined;
let files: ReturnType<typeof fileReader> | undefined;
let hcFileState: ReturnType<typeof hcFiles> | undefined;
let voices: ReturnType<typeof voiceControl> | undefined;
const seen = config && focusReceipts(config);
let world = emptyWorld();
let focusedKey: string | null = null;
let preview: ReturnType<typeof hcPreviews> | undefined;
let localSeen: ((key: string, finish: unknown) => void) | undefined;
let terminal: ReturnType<typeof focusedTerminal> | undefined;
const ipc = startIpc((send, signal, blocked, binary) => {
  let hc: HcTerminals | undefined;
  if (config || !useOvis) terminal = focusedTerminal(config ? ovisDesk(config) : hcDesk(() => hc), frame => {
    if (frame.type === "terminal.state") card?.sync();
    send(frame);
  }, blocked, binary);
  const ovisPreview = config && deskPreviews(config, send, signal, () => world);
  preview = useOvis ? ovisPreview || undefined : hcPreviews(() => hc, send, signal, () => world);
  let ovisCard: ReturnType<typeof deskCard> | undefined;
  const activity = config && deskActivity(config, send, signal, () => world, (key, kind) => {
    ovisPreview && ovisPreview.notify(key);
    ovisCard?.notify(key, kind);
  }, () => ovisCard?.speechWatch());
  const hcAgents = !useOvis ? hcHire(() => hc, () => world) : null;
  hire = hireDesk(config ? ovisHire(config, () => world) : hcAgents, send, signal);
  notes = notebook(config, send, signal);
  usage = usageReader(config, send, signal);
  const hcBoards = useOvis ? undefined : hcPulls(() => hc, send, signal);
  pulls = config ? pullBoards(config, send, signal, () => world) : hcBoards?.request;
  if (config) files = fileReader(config, send, signal, () => world, binary, blocked);
  else if (!useOvis) {
    hcFileState = hcFiles(() => hc, key => terminal?.focusedAgent(key), send, signal, binary, blocked);
    files = hcFileState.request;
  }
  let speaks = engine.installed();
  const snapshot = () => send({ type: "world.snapshot", ...world });
  function publish(event: OvisEvent) {
    if (signal.aborted) return;
    const withVoice = (machine: MachineRoster) => ({ ...machine, voiceConfigured: card?.enabled, speechInstalled: speaks });
    if (event.kind === "roster") event = { ...event, machine: withVoice(event.machine) };
    if (event.kind === "snapshot") event = { ...event, machines: event.machines.map(withVoice) };
    if (event.kind === "dismiss" && event.closed && terminal?.focusedAgent(event.key)?.terminalId === event.terminalId) {
      terminal?.lost(event.machineId, event.paneId);
    }
    const { model, patch } = reduce(world, event, { readOnly: !useOvis });
    world = model;
    if (event.kind === "snapshot") snapshot();
    else send({ type: "world.patch", ...patch });
    terminal?.(world);
    hcFileState?.sync();
    hcBoards?.sync();
    card?.sync();
    activity?.();
  }
  if (!useOvis) localSeen = (key, raw) => {
    const agent = world.agents[key], request = seenFinishBody(raw), finish = agent?.finish;
    if (!hc || !agent?.capabilities.seen || agent.attention !== "done" || !request || !finish || request.id !== finish.id
      || seenFinishKey(request) !== seenFinishKey(finish) || !hc.roster.terminalFor(agent)) return;
    publish({ kind: "seen", at: Math.floor(performance.now()), finishes: [finish] });
  };
  dismiss = dismissAgent(config ? ovisDismiss(config) : hcAgents?.dismiss ?? null, send, signal, () => world, publish);
  const sample = voicePreview(engine, signal, send, binary);
  if (config && terminal) card = ovisCard = deskCard(config, voice, terminal, send, signal, () => world, publish, binary, engine, sample,
    ovisPreview ? ovisPreview.shared : undefined, () => activity?.());
  else if (terminal && !useOvis) card = hcCard(() => hc, voice, terminal, send, signal, () => world, publish, binary, engine, sample);
  deskAction = card?.action ?? sample.action;
  snapshot();
  // The engine can be installed or removed at any time, also by another World.
  function syncSpeech() {
    if (engine.installed() !== speaks) publish({ kind: "speech", at: Math.floor(performance.now()), enabled: speaks = !speaks });
  }
  const control = voices = voiceControl(installer, () => card?.missing, frame => { syncSpeech(); send(frame); }, signal);
  control.sync();
  const linkState = (state: string) => send({ type: "link.state", state });
  if (useOvis) void discover(signal, publish, linkState, undefined, config, terminal?.lost);
  else void discoverHc(() => {
    if (!settings) throw new Error("Invalid World config");
    return hcTarget(settings.ssh);
  }, signal, publish, linkState, connection => {
    hc = connection;
    hcFileState?.sync();
    if (!connection) hcBoards?.sync();
  }, () => {
    card?.sync();
    hcBoards?.sync();
  });
  const clock = setInterval(() => {
    const at = Math.floor(performance.now());
    if (Object.values(world.agents).some(a => a.awayUntil !== undefined && a.awayUntil <= at)) publish({ kind: "tick", at });
    syncSpeech();
    control.sync();
  }, 1000);
  signal.addEventListener("abort", () => {
    clearInterval(clock);
    terminal?.dispose();
  }, { once: true });
  return snapshot;
}, key => {
  focusedKey = key;
  terminal?.(world, key);
  hcFileState?.sync();
  card?.focus(key);
}, (key, finish) => {
  if (localSeen) localSeen(key, finish);
  else seen?.(focusedKey ? terminal?.focusedAgent(key) : (world.needsSnapshot ? undefined : world.agents[key]), finish);
},
msg => deskAction?.(msg), msg => hire?.(msg), msg => dismiss?.(msg),
msg => void preview?.(msg), msg => void usage?.(msg), msg => pulls?.(msg), msg => voices?.action(msg), msg => files?.(msg),
msg => void notes?.(msg));
process.stdout.write(`OVIS_WORLD_IPC 1 ${ipc.port} ${ipc.token}\n`);
await ipc.closed;
// A cancelled download deletes its files.
await Promise.all([voices?.idle(), offline.stopLocal()]);
process.exit(0);
