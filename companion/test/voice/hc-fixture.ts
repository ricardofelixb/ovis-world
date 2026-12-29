import assert from "node:assert/strict";
import { chmod } from "node:fs/promises";
import type { Terminal } from "../../src/hc/roster";
import { fakeHc, rpc } from "../fake-hc";
import { testProfile } from "../profile";

export async function voiceHc(root: string, { prompt, answer, harness = "codex", helper = false, delay = 220,
  onFinish }: { prompt: string; answer: string; harness?: string; helper?: boolean; delay?: number; onFinish?: () => void }) {
  const lead: Terminal = { address: "other", state: "live", created_ms: 1, cwd: root, argv: ["pi"], status: { state: "idle", app: "pi" } };
  const desk: Terminal = { ...lead, address: "p1", argv: [harness], status: { state: "idle", app: harness }, turn: 0,
    ...(helper && { parent: lead.address }) };
  let seq = 0, turn = 0;
  let visible = `› Previous question\n\n● Old answer.\n\n› Ask anything`;
  const pending = new Set<ReturnType<typeof setTimeout>>();
  const sent: unknown[] = [];
  const fake = await fakeHc({ terminals: [desk, ...(helper ? [lead] : [])], onCall({ method, id, params }, peer) {
    if (method === "terminal.send") {
      assert.deepEqual(params, { terminal: desk.address, text: prompt });
      sent.push(params);
      peer.write(rpc(id, { turn, status: { state: "idle" }, started: null }));
      status("working");
      const timer = setTimeout(() => {
        pending.delete(timer);
        visible = `› ${prompt}\n\n● ${answer}\n\n› Ask anything`;
        onFinish?.();
        status("done");
        event("turn", { turn: ++turn, state: "done" });
      }, delay);
      pending.add(timer);
      return true;
    }
    if (method === "terminal.read") {
      assert.deepEqual(params, { terminal: desk.address, lines: 0 });
      peer.write(rpc(id, { text: visible, complete: true, how: "screen" }));
      return true;
    }
  } });
  function event(type: string, data: object) {
    fake.notify({ jsonrpc: "2.0", method: "event", params: { seq: ++seq, type, terminal: desk.address, data } });
  }
  function status(state: string) { event("status", { status: { state, app: harness }, reported: true }); }

  let installed = false;
  try {
    const transcribed = await installFakeStt(root, prompt);
    installed = true;
    return { sent, calls: fake.calls, controls: fake.controls, transcribed,
      env: { ...testProfile(root), HC_SOCKET: fake.path },
      async close() { for (const timer of pending) clearTimeout(timer); await fake.close(); },
    };
  } finally { if (!installed) await fake.close(); }
}

export async function installFakeStt(root: string, prompt: string) {
    const stt = `${root}/ovis-world/local-stt`;
    const cli = `${stt}/whisper-cli`;
    const takes = `${root}/transcribed`;
    await Bun.write(`${stt}/ggml-base.bin`, "fixture");
    await Bun.write(cli, `#!${process.execPath}
const wav = Buffer.from(await Bun.stdin.arrayBuffer());
if (wav.toString("ascii", 0, 4) !== "RIFF" || wav.length <= 6400 || !wav.subarray(44).some(x => x !== 0)) process.exit(1);
await Bun.write(${JSON.stringify(takes)}, "captured");
console.log(${JSON.stringify(prompt)});
`);
    await chmod(cli, 0o700);
    // A stale hosted setting must still use the local executable, not HTTP.
    await Bun.write(`${root}/ovis-world/config.json`, JSON.stringify({ transcribe_via: "vps" }));
    return () => Bun.file(takes).exists();
}
