// Explicit live test only. Never select a pre-existing workspace, fall back to
// another machine/model, retry a write or persist a terminal or transcript.
import { mkdtemp, rmdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { createOvisClient } from "../companion/vendor/ovis/packages/sdk/index";
import { configuredHost, configuredVoice } from "../companion/src/ovis/connect";
import { canDrive } from "../companion/src/ovis/send";
import { transcribeLocal } from "../companion/local-stt";
import { desktop } from "../companion/test/acceptance/desktop";
import { wav } from "../companion/test/acceptance/scenarios";

const model = "openai-codex/gpt-6.3-astra";
const bootstrap = "For this disposable test reply only with the word zenith.";
const outside = "orbitcheck: reply only with the word starlit.";
const dictated = "Please reply with the word ready.";
const draft = `WASDv\n${dictated}`;
const opts = () => ({ signal: AbortSignal.timeout(15000) });
let stage = "preflight";
function requireSafe(ok: unknown, reason: string): asserts ok {
  if (!ok) { console.error("REFUSED", reason); throw Error(); }
}
async function until(check: () => Promise<boolean>, reason: string) {
  const end = performance.now() + 65000;
  while (!await check()) {
    requireSafe(performance.now() < end, reason);
    await Bun.sleep(400);
  }
}
async function exercise() {
  requireSafe(Bun.argv[2] === "--new-disposable-pi", "requires explicit fresh Pi");
  const config = await configuredHost();
  requireSafe((await configuredVoice(config)).via === "offline", "offline dictation only");
  requireSafe(await transcribeLocal(await Bun.file(wav).bytes()) === dictated, "recording mismatch");
  const sdk = createOvisClient(config);
  const cwd = await mkdtemp(`${tmpdir()}/meridian-`);
  try {
    const machines = (await sdk.machines.list(opts())).machines.filter(m => m.state === "connected" && /^omarchy$/i.test(m.name));
    requireSafe(machines.length === 1 && machines[0]?.enabled, "unique connected Omarchy required");
    const pc = sdk.machine(machines[0]!.id);
    const panes = () => pc.terminals.list({ passive: true, ...opts() });
    const drive = async () => requireSafe(await canDrive(sdk.transport, opts().signal), "drive not granted");
    await drive();
    const previous = await panes();
    const spaces = await pc.workspaces.list({ passive: true, ...opts() });
    stage = "launch";
    // Ovis holds first_message without an attached requesting page. Supply
    // Pi's startup argument instead; never type into an unverified session.
    const created = await pc.workspaces.create({ cwd, label: "Meridian QA",
      agent: { kind: "pi", args: ["--model", model, "--thinking", "high", "--no-tools", "--no-mcp", "--", bootstrap] }, ...opts() });
    const { pane_id: id, workspace_id: workspace } = created;
    requireSafe(id && workspace && !previous.some(p => p.pane_id === id) && !spaces.some(w => w.workspace_id === workspace), "not a new pane and workspace");
    const live = pc.sessions.get(id);
    let terminal = "", binding = "", history = "";
    async function owned() {
      const p = (await panes()).find(p => p.pane_id === id);
      requireSafe(p && p.workspace_id === workspace && p.cwd === cwd && !p.parent_pane_id && p.terminal_id &&
        !previous.some(old => old.terminal_id === p.terminal_id) && (!terminal || p.terminal_id === terminal), "ownership changed");
      terminal = p.terminal_id;
      return p;
    }
    async function status() {
      const p = await owned();
      const row = (await pc.sessions.list(opts())).find(r => r.paneId === id);
      requireSafe(row && row.workspaceId === workspace && row.terminalId === terminal && p.agent === "pi" && row.agent === "pi" &&
        !row.targetRefusal && row.target?.machineId === pc.id && row.target.paneId === id && row.target.binding &&
        (!binding || binding === row.target.binding), "unconfirmed Pi selection");
      binding = row.target.binding;
      return { status: row.status, target: row.target };
    }
    async function ready() {
      await drive();
      const prompt = await live.prompt(opts());
      requireSafe(!prompt.restored && prompt.prompt === null, "pending prompt");
      const row = await status();
      requireSafe(row.status === "idle" || row.status === "done", "not at rest");
      return row.target;
    }
    async function confirmed(messages: string[], reply: string) {
      const page = await live.read({ prompts: 5, ...opts() });
      if (!page.history_id || page.unavailable || page.source === "scrollback") return false;
      requireSafe(!history || history === page.history_id, "history changed");
      history = page.history_id;
      const turns = page.turns.map(t => ({ role: t.role, text: t.parts.flatMap(p => p.kind === "text" && !p.failed ? [p.text] : []).join("\n").trim() }));
      const sent = turns.filter(t => t.role === "user");
      requireSafe(sent.every((t, i) => t.text === messages[i]), "unexpected or duplicate user turn");
      return sent.length === messages.length && turns.at(-1)?.role === "assistant" && turns.at(-1)?.text.toLowerCase() === reply;
    }
    try {
      stage = "bootstrap";
      requireSafe(created.agent_started && !created.first_message, "unexpected launch receipt");
      await until(async () => {
        const p = await owned();
        return p.agent === "pi" && ["idle", "done"].includes(p.agent_status) && await confirmed([bootstrap], "zenith");
      }, "bootstrap not confirmed");
      await ready();
      console.log("PASS isolated Pi bootstrap, drive and confirmed target");
      const salt = crypto.randomUUID();
      const owner = new Bun.CryptoHasher("sha256").update(salt + [pc.id, workspace, id, terminal, binding].join("\n")).digest("hex");
      let sent = false, released = false, working = false, failed = false;
      async function step(label: string, dir: string) {
        if (failed) return;
        stage = label;
        console.log("STEP", label);
        const permit = (name: string) => Bun.write(`${dir}/stop${name}`, "ok");
        if (label === "roster") { await ready(); await permit("seat"); }
        if (label === "boot") {
          requireSafe(!sent, "already sent");
          sent = true;
          const result = await live.send(outside, { target: await ready(), ...opts() });
          requireSafe(result.ok && !result.pending, "outside send uncertain");
          await until(async () => await confirmed([bootstrap, outside], "starlit") && (await status()).status !== "working", "outside not mirrored");
          await ready();
          await permit("type");
        }
        if (label === "draft") {
          const screen = await live.terminal.read(opts());
          requireSafe(screen.pane_id === id && screen.workspace_id === workspace && screen.text.includes("WASDv") && screen.text.includes(dictated), "draft not visible");
          requireSafe(!released && await confirmed([bootstrap, outside], "starlit"), "automatic submission");
          await ready();
          released = true;
          await permit("enter");
        }
        if (label === "working") working = true;
      }
      let pending = Promise.resolve();
      try {
        await desktop("scratch", null, 240000, (line, _pid, _child, dir) => {
          if (line.startsWith("STEP ")) pending = pending.then(() => step(line.slice(5), dir)).catch(() => { failed = true; });
          if (line.startsWith("TIMEOUT ") || line.startsWith("REFUSED ")) console.error(line);
        }, [], { RUN_SALT: salt, QA_OWNER: owner, QA_WAV: wav, QA_TEXT: dictated });
      } finally { await pending; }
      requireSafe(!failed && sent && released && working, "incomplete exchange");
      stage = "post-close";
      const active = (await status()).status === "working";
      console.log(JSON.stringify({ afterExitWorking: active }));
      await until(async () => await confirmed([bootstrap, outside, draft], "ready") && (await status()).status !== "working", "reply not confirmed");
      requireSafe(active, "working not witnessed after exit");
      console.log("PASS one exact multiline turn and final reply after exit");
    } finally {
      await owned();
      await live.terminal.close(opts());
      await until(async () => !(await panes()).some(p => p.pane_id === id || p.terminal_id === terminal), "cleanup incomplete");
      console.log("PASS owned pane removed");
    }
  } finally {
    await sdk.close();
    await rmdir(cwd);
  }
}
try { await exercise(); } catch {
  console.error("Live check stopped at", stage, "(no retry)");
  process.exitCode = 1;
}
