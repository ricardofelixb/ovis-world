import type { Send } from "../ipc/server";
import type { AgentRecord, WorldModel } from "../model";
import type { SpeechEngine } from "../voice/engine";
import { endReply, player } from "../voice/reply";
import type { SpeechVoice } from "../voice/speech";
import type { Terminal } from "./roster";
import { prose } from "./prose";
import { lastAnswer, screenProse } from "./screen-text";
import type { HcTerminals } from "./terminal";
import { readTranscript } from "./transcript";

type Reply = { agent_key: string; confirm_id: string; voice: SpeechVoice };
type Playback = {
  scope: HcTerminals; agent: AgentRecord; request: Reply; controller: AbortController;
  answer?: { baseline: number; prompt: string }; timer?: ReturnType<typeof setTimeout>; reading?: { turn: number | undefined };
};

const ANSWER_WAIT_MS = 30 * 60 * 1000;
const atRest = (terminal?: Terminal) => terminal?.status?.state === "idle" || terminal?.status?.state === "done";

export function hcSpeech(connection: () => HcTerminals | undefined, world: () => WorldModel, owner: AbortSignal,
  send: Send, binary: (packet: Buffer) => void, engine: SpeechEngine, waitMs = ANSWER_WAIT_MS) {
  const play = player(engine, send, binary);
  let active: Playback | undefined;
  function stop() {
    if (!active) return;
    clearTimeout(active.timer);
    active.controller.abort();
    active = undefined;
  }
  owner.addEventListener("abort", stop, { once: true });
  const unavailable = (request: Pick<Reply, "agent_key" | "confirm_id">) => endReply(send, request.agent_key, request.confirm_id, "Voice unavailable");
  const empty = (turn: Playback) => {
    if (active !== turn || owner.aborted) return;
    stop();
    endReply(send, turn.request.agent_key, turn.request.confirm_id, turn.answer ? "" : "No reply to play.");
  };
  function current(turn: Playback) {
    if (owner.aborted || world().needsSnapshot || turn.scope.client !== connection()?.client) return;
    const live = world().agents[turn.agent.key];
    if (live?.freshness !== "live" || live.terminalId !== turn.agent.terminalId || live.previewStamp !== turn.agent.previewStamp ||
        live.resting || live.pendingPrompt || live.attention === "blocked") return;
    return turn.scope.roster.terminalFor(live);
  }
  function sync() {
    const turn = active;
    if (!turn) return;
    const terminal = current(turn);
    if (!terminal?.status || ["blocked", "error", "sleeping"].includes(terminal.status.state)) return empty(turn);
    if (turn.reading) {
      if (!atRest(terminal) || turn.reading.turn !== terminal.turn) empty(turn);
      return;
    }
    if (!atRest(terminal)) {
      if (!turn.answer) empty(turn);
      return;
    }
    if (turn.answer && !(typeof terminal.turn === "number" && terminal.turn > turn.answer.baseline)) return;
    clearTimeout(turn.timer);
    turn.reading = { turn: terminal.turn };
    void read(turn, terminal);
  }
  async function read(turn: Playback, terminal: Terminal) {
    const signal = turn.controller.signal;
    const { client, roster } = turn.scope;
    const stillReading = () => {
      const live = active === turn ? current(turn) : undefined;
      if (live?.address === terminal.address && live.created_ms === terminal.created_ms
        && atRest(live) && live.turn === turn.reading?.turn) return live;
    };
    try {
      const machine = roster.hireMachine(turn.agent.machineId);
      const data = machine && await readTranscript(client, machine.on, terminal, turn.agent.agentKind ?? "", false, signal);
      let live = stillReading();
      if (!live) return empty(turn);
      const prompt = prose(turn.answer?.prompt ?? "", 200);
      let text: string;
      if (data && (!turn.answer || (prompt && data.prompt === prompt))) text = data.text;
      else {
        const screen = await client.call<{ text: string }>("terminal.read", { terminal: terminal.address, lines: 0 },
          AbortSignal.any([signal, AbortSignal.timeout(5000)]));
        live = stillReading();
        if (!live) return empty(turn);
        text = lastAnswer(screen.text, turn.answer?.prompt);
      }
      if (!(await play(turn.request, text || screenProse(live.status?.msg), signal))) empty(turn);
      if (active === turn) stop();
    } catch { empty(turn); }
  }
  function start(scope: HcTerminals, agent: AgentRecord, { agent_key, confirm_id, voice }: Reply, answer?: Playback["answer"]) {
    stop();
    if (owner.aborted) return;
    const request = { agent_key, confirm_id, voice };
    if (!engine.installed()) return unavailable(request);
    const turn: Playback = active = { scope, agent, request, controller: new AbortController(), answer };
    if (answer) turn.timer = setTimeout(() => empty(turn), waitMs);
    // The turn can advance while terminal.send is still awaiting its receipt.
    sync();
  }
  return { stop, sync, unavailable,
    answer: (scope: HcTerminals, agent: AgentRecord, request: Reply, baseline: number, prompt: string) =>
      start(scope, agent, request, { baseline, prompt }),
    replay: (scope: HcTerminals, agent: AgentRecord, request: Reply) => start(scope, agent, request),
  };
}
