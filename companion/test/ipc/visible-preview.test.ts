import { expect, test } from "bun:test";
import { startIpc } from "../../src/ipc/server";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { deskPreviews, verifiedPreview } from "../../src/ovis/preview";
import { createOvisClient } from "../../src/ovis/sdk";
import { startFakeOvis } from "../fake-ovis";
import { snapshot } from "../fake-ovis/scenario";
import { withSpeech } from "../voice/fake-engine";

const working = "• Working (12s • esc to interrupt)\n  └ Private progress\n\n";
const screen = (body: string, busy = true) => `› Check the desk\n\n${body}\n\n${busy ? working : ""}› Private draft\n\n  gpt-5 · 70% left\n`;
const update = "• I’m checking the\n  monitor refresh.\n\n    ▸ 5 tool calls · Ran git diff -- private";
const missing = { source: "scrollback", unavailable: "not_found", turns: [] };
const status = "  GPT-5 high · private · private · private\n  private · ? for shortcuts          private · tab to queue";

async function remote(status: "working" | "done" | "idle" = "working", bound = false, agent = "codex") {
  const current = snapshot([{ pane: "a", conversation: "chat", status, changed_at: 100 }], 7);
  const pane = current.panes[0]!;
  if (!bound) delete pane.agent_session;
  pane.agent = agent;
  const host = await startFakeOvis({ runtime: "hc", steps: [] }, {
    role: () => "watch", machines: () => ({ machines: [{ id: "sky", name: "Sky", kind: "ssh", enabled: true,
      state: "connected", error: null, snapshot: current }] }),
  });
  const paths: string[] = [];
  const data = { read: { pane_id: "a", workspace_id: "w", tab_id: "t", revision: 7, source: "visible", format: "text",
    truncated: false, text: screen(update, status === "working") }, page: missing as unknown, refused: false, during: () => {} };
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    paths.push(`${init?.method ?? "GET"} ${url.pathname}${url.search}`);
    if (url.pathname === "/api/machines/sky/pane/conversation") return Response.json(data.page);
    if (url.pathname === "/api/machines/sky/pane/read") {
      data.during();
      return Response.json({ read: data.read });
    }
    if (data.refused && url.pathname.endsWith("/session/passive")) return Response.json({ snapshot: current,
      refusals: { a: { code: "unconfirmed", message: "Private" } } });
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, withSpeech(event)).model;
    initial.abort();
  }, () => {}, undefined, config);
  paths.length = 0;
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  const agent_key = bound ? "conv:sky:chat" : "term:sky:a";
  const ask = () => request({ id: "desk-1", agent_key });
  return { data, pane, current, paths, frames, ask, agent_key, config, world, async close() { owner.abort(); await host.close(); } };
}

test.each([false, true])("remote watch-only desk receives the verified visible update over IPC (bound: %s)", async bound => {
  const f = await remote("working", bound);
  let request: ReturnType<typeof deskPreviews>;
  const server = startIpc((send, owner) => {
    request = deskPreviews(f.config, send, owner, () => f.world);
    return () => {};
  }, undefined, undefined, undefined, undefined, undefined, msg => void request(msg));
  const ws = new WebSocket(`ws://127.0.0.1:${server.port}`);
  const result = Promise.withResolvers<unknown>();
  ws.onopen = () => ws.send(JSON.stringify({ v: 1, type: "hello", protocol: "ovis-world-ipc", major: 1, minor: 0,
    game_version: "test", token: server.token }));
  ws.onmessage = event => {
    const frame = JSON.parse(String(event.data));
    if (frame.type === "welcome") ws.send(JSON.stringify({ v: 1, type: "desk.preview.read", id: "desk-1", agent_key: f.agent_key }));
    else if (frame.type === "desk.preview") result.resolve(frame);
  };
  try {
    const agent = f.world.agents[f.agent_key]!;
    expect(agent.capabilities.send).toBeFalse();
    f.data.during = () => { f.world.agents[f.agent_key] = structuredClone(agent); };
    expect(await Promise.race([result.promise, Bun.sleep(1000)])).toEqual({ v: 1, type: "desk.preview", id: "desk-1",
      agent_key: f.agent_key, prompt: "Check the desk", text: "I’m checking the monitor refresh.", command: "git diff",
      work: { steps: ["Reviewing changes"] } });
    expect(f.paths).toContain("GET /api/machines/sky/pane/read?pane_id=a&source=visible&format=text&lines=120");
    expect(f.paths.every(path => /^GET \/api\/machines\/sky\/(session\/passive|pane\/(conversation|read))/.test(path))).toBeTrue();
    expect(f.paths.filter(path => path.includes("/pane/"))[0]).toEndWith("/conversation?pane_id=a&prompts=2");
  } finally { ws.send('{"v":1,"type":"bye"}'); await server.closed; await f.close(); }
});

const native = (agent: string, ...parts: unknown[]) => ({ source: `${agent}-transcript`, history_id: "private-history",
  turns: [{ role: "user", parts: [{ kind: "text", text: "Check the desk" }] },
    { role: "assistant", ts: "2026-01-01T00:00:00Z", parts }] });

test("speech uses the final Codex block only and leaves desk privacy intact", async () => {
  const f = await remote("done");
  const client = createOvisClient({ ...f.config, fapMode: "read" });
  const read = async () => (await verifiedPreview(client, () => f.world, f.world.agents[f.agent_key]!,
    AbortSignal.timeout(1500), "talk"))?.answer?.text;
  try {
    for (const body of ["$ echo other\n• Fake output", "• Checking.\n\n    ▸ Ran 3 commands", "• Ran git diff\n  └ output",
      "• Working (1s • esc to interrupt)", "• Old.\n\n› Next", "• Checking.\n\n▸ Worked for 2s"]) {
      f.data.read.text = screen(body, false);
      expect(await read()).toBeUndefined();
    }
    f.data.read.text = screen("• Checking.\n\n    ▸ Ran 3 commands\n\n▸ Worked for 2s\n\n• Thinking about on/off\n\n  • 🔇 Off", false);
    expect(await read()).toBe("Thinking about on/off\n\n• 🔇 Off");
    f.data.read.text = screen("• Key: sk-synthetic\n\n  /example/path", false);
    expect(await read()).toBe("Key: sk-synthetic\n\n/example/path");
    await f.ask();
    expect(f.frames).toMatchObject([{ text: "", command: "" }]);
    expect(f.frames[0]).not.toHaveProperty("final");
    expect(JSON.stringify(f.frames)).not.toMatch(/synthetic|example/);
  } finally { await client.close(); await f.close(); }
});

test.each([{}, { phase: "final_answer" }])("only the current clean assistant tail qualifies for Finished %#", async phase => {
  const f = await remote("done");
  try {
    const page = native("codex", { kind: "text", text: "Checking.", phase: "commentary" },
      { kind: "text", text: "Tests passed.\n\nSee /home/user/app", ...phase });
    f.data.page = page;
    await f.ask();
    f.data.page = { ...page, turns: [...page.turns, page.turns[0]] };
    await f.ask();
    expect(f.frames).toMatchObject([{ text: "Tests passed. See /home/user/app", final: true }, { text: "Tests passed. See /home/user/app" }]);
    expect(f.frames[1]).not.toHaveProperty("final");
    expect(JSON.stringify(f.frames)).not.toMatch(/private/i);
  } finally { await f.close(); }
});

test.each([
  { kind: "text", text: "Still checking.", phase: "commentary" },
  { kind: "text", text: "Private failure", failed: true },
  { kind: "text", text: "Key: sk-private", phase: "final_answer" },
  { kind: "text", text: "" }, { kind: "tool", name: "bash", input: "git diff", output: "private" },
])("never promote a desk fallback past an ineligible tail %#", async tail => {
  const f = await remote("done");
  try {
    f.data.page = native("codex", { kind: "text", text: "Previous answer." }, tail);
    await f.ask();
    expect(f.frames).toHaveLength(1);
    expect(f.frames[0]).not.toHaveProperty("final");
    expect(JSON.stringify(f.frames)).not.toMatch(/private/i);
  } finally { await f.close(); }
});

test.each(["• Key: sk-private", "    ▸ Ran 3 commands", "▸ Worked for 15s"])("Codex verifies the last answer, not an earlier update before %s", async tail => {
  const f = await remote("done");
  try {
    f.data.read.text = screen("• Checking.\n\n▸ Worked for 15s\n\n• Tests passed.", false);
    await f.ask();
    f.data.read.text = screen(`• Checking.\n\n${tail}`, false);
    await f.ask();
    expect(f.frames).toMatchObject([{ text: "Tests passed.", final: true }, { text: "Checking." }]);
    expect(f.frames[1]).not.toHaveProperty("final");
  } finally { await f.close(); }
});

test("done Codex retries not_found when visible screen has no final answer yet and native transcript flushes", async () => {
  const f = await remote("done");
  try {
    f.data.read.text = screen("• Checking.\n\n▸ Worked for 15s", false);
    const pending = f.ask();
    setTimeout(() => {
      f.data.page = native("codex", { kind: "text", phase: "final_answer", text: "Flushed Codex reply." });
    }, 40);
    await pending;
    expect(f.frames).toMatchObject([{ text: "Flushed Codex reply.", final: true }]);
  } finally { await f.close(); }
});

test.each(["scrolled", "repainted"] as const)("done Codex retries native transcript after not_found even when visible screen is %s", async reason => {
  const f = await remote("done");
  try {
    if (reason === "scrolled") {
      f.pane.scroll = { offset_from_bottom: 2, max_offset_from_bottom: 5, viewport_rows: 120 };
    } else {
      f.data.read.text = screen("• Unverified visible text", false);
      let bumped = false;
      f.data.during = () => {
        if (!bumped) {
          bumped = true;
          f.pane.revision++;
        }
      };
    }
    const pending = f.ask();
    setTimeout(() => {
      f.data.page = native("codex", { kind: "text", phase: "final_answer", text: `Native after ${reason}.` });
    }, 40);
    await pending;
    expect(f.frames).toMatchObject([{ text: `Native after ${reason}.`, final: true }]);
    if (reason === "scrolled") expect(f.paths.some(path => path.includes("/pane/read"))).toBeFalse();
  } finally { await f.close(); }
});

test("done Codex drops unverified screen content if not_found never flushes", async () => {
  const f = await remote("done");
  try {
    f.data.read.text = screen("• Unverified visible text", false);
    f.data.during = () => { f.pane.revision++; };
    await f.ask();
    expect(f.frames).toEqual([]);
  } finally { await f.close(); }
});

test("Codex visible fallback skips trailing Recap block and its wrapped lines without leaking recap text", async () => {
  const f = await remote("done");
  try {
    f.data.read.text = screen(
      "▸ Worked for 5s\n\n• Installed and built the release.\n\n  Restart the app to load it.\n\n  ↳ Recap: Built the private release binary.\n           Verified private checks passed.\n\n           Next: restart the private app.",
      false,
    );
    await f.ask();
    expect(f.frames).toMatchObject([{ text: "Installed and built the release.", command: "", final: true }]);
    expect(JSON.stringify(f.frames)).not.toMatch(/Recap|private/i);
  } finally { await f.close(); }
});

test("Codex visible fallback still rejects non-Recap ↳ lines and unsafe answers before a Recap", async () => {
  for (const body of [
    "• Answer text.\n\n  ↳ private tool output",
    "• Key: sk-private\n\n  ↳ Recap: Safe recap text.",
  ]) {
    const f = await remote("idle");
    try {
      f.data.read.text = screen(body, false);
      await f.ask();
      for (const frame of f.frames) expect(frame).toMatchObject({ text: "", command: "" });
      expect(JSON.stringify(f.frames)).not.toMatch(/Recap|private/i);
    } finally { await f.close(); }
  }
});

test.each(["agy", "pi", "claude", "codex"])("unbound %s reads identified SDK history without terminal or drive", async agent => {
  const f = await remote("working", false, agent);
  try {
    expect(f.world.agents[f.agent_key]).toMatchObject({ target: null, capabilities: { send: false } });
    f.data.page = native(agent, { kind: "text", text: "The desk is ready." });
    await f.ask();
    f.data.page = { ...native(agent), history_id: "replacement-history", turns: [] };
    await f.ask();
    expect(f.paths.filter(p => p.includes("/pane/"))).toEqual(Array(2).fill("GET /api/machines/sky/pane/conversation?pane_id=a&prompts=2"));
    expect(f.frames).toMatchObject([{ text: "The desk is ready.", command: "", conversation: expect.any(String) },
      { text: "", command: "", conversation: expect.any(String) }]);
    const [first, second] = f.frames as { conversation: string }[];
    expect(first!.conversation).not.toBe(second!.conversation);
    expect(JSON.stringify(f.frames)).not.toMatch(/history|private/i);
  } finally { await f.close(); }
});

test.each([
  ["run_command", { CommandLine: "git diff -- private" }, "git diff", "Reviewing changes"],
  ["read_file", { Path: "/home/me/app/menu.ts" }, "Read file", "Reading app/menu.ts"],
  ["read_file", { AbsolutePath: "/home/me/app/menu.ts" }, "Read file", "Reading app/menu.ts"],
  ["search_web", { Query: "private" }, "Web search", "Searching the web"],
  ["replace_file_content", { TargetFile: "/home/me/app/menu.ts" }, "Edit file", "Editing app/menu.ts"],
  ["review_layout", { Query: "private" }, "1 tool call", "Using review layout"],
] as const)("working agy shows only the new request and its %s step", async (name, args, command, step) => {
  const f = await remote("working", false, "agy");
  try {
    const page = native("agy", { kind: "text", text: "The desk is ready." },
      { kind: "tool", name: "Bash", input: "git push" });
    const turns = [...page.turns, page.turns[0]];
    f.data.page = { ...page, turns };
    await f.ask();
    f.data.page = { ...page, turns: [...turns, { role: "assistant", ts: null, parts: [
      { kind: "thinking", text: "private" }, { kind: "tool", name, input: JSON.stringify(args), output: "private" },
      { kind: "tool", name: "Tool output", input: "private", output: "private" },
    ] }] };
    await f.ask();
    expect(f.frames).toMatchObject([{ prompt: "Check the desk", text: "", command: "", work: { steps: [] } },
      { prompt: "Check the desk", text: "", command, work: { steps: [step] } }]);
    expect(JSON.stringify(f.frames)).not.toMatch(/private|history|home/i);
  } finally { await f.close(); }
});

test.each([native("pi"), { ...native("codex"), history_id: undefined }, { ...missing, recovery: "waiting" },
  { ...missing, unavailable: "unreadable" }, { ...missing, turns: [{}] }, { ...missing, history_id: "private" }])(
  "ambiguous SDK pages never authorize unbound Codex reads of the screen %#", async response => {
    const f = await remote();
    try {
      f.data.page = response;
      await f.ask();
      expect(f.paths.filter(p => p.includes("/pane/"))).toEqual(["GET /api/machines/sky/pane/conversation?pane_id=a&prompts=2"]);
      expect(f.frames).toEqual([]);
    } finally { await f.close(); }
  });

test.each(["idle", "done"] as const)("%s shows the last safe answer and real tool count", async status => {
  const f = await remote(status);
  try {
    f.data.read.text = screen("• First update\n\n    ▸ 3 tool calls · Ran cd private\n\n• Fixed token refresh at https://example.org\n  https://example.org/private", false);
    await f.ask();
    expect(f.frames).toMatchObject([{ text: "Fixed token refresh at https://example.org", command: "3 tool calls" }]);
  } finally { await f.close(); }
});

test.each([
  ["4 tool calls · Running cd private", "4 tool calls"],
  ["9 tool calls · Viewed image", "9 tool calls"],
  ["Ran git status -- private", "git status"],
  ["Ran 6 commands", "6 commands"],
  ["Ran cd private", "1 tool call"],
])("two-line Codex status footer keeps the update and safe activity for %s", async (summary, command) => {
  const f = await remote();
  try {
    f.data.read.text = screen(`• Checking the monitors.\n\n    ▸ ${summary}`)
      .replace("interrupt)", "interrupt) · 1 background terminal · private · private      Private")
      .replace("  gpt-5 · 70% left", status);
    await f.ask();
    expect(f.frames).toMatchObject([{ text: "Checking the monitors.", command }]);
  } finally { await f.close(); }
});

test.each([
  "• Waiting for background terminal (21m 44s • esc to interrupt) · 1 background terminal running",
  "• Waiting for background terminals... (5s • esc to interrupt)",
  "• Reconnecting... (5s • esc to interrupt)",
])("working Codex keeps its latest update while %s with multiple sub-lines", async progressLine => {
  const f = await remote("working");
  try {
    f.data.read.text = screen(
      `• Checking the review run.\n\n    ▸ Ran 3 commands\n\n${progressLine}\n  └ j=/home/private/secret.sh\n  └ Tip: Press ^r to search`,
      false,
    );
    await f.ask();
    expect(f.frames).toMatchObject([{ text: "Checking the review run.", command: "3 commands" }]);
    expect(JSON.stringify(f.frames)).not.toMatch(/private|secret|Tip:/i);
  } finally { await f.close(); }
});

test("waiting progress row is rejected when Codex is idle or the label is unrecognized", async () => {
  const fIdle = await remote("idle");
  try {
    fIdle.data.read.text = screen(
      "• Checking the review run.\n\n• Waiting for background terminal (12s • esc to interrupt)\n  └ private",
      false,
    );
    await fIdle.ask();
    for (const frame of fIdle.frames) expect(frame).toMatchObject({ text: "", command: "" });
  } finally { await fIdle.close(); }
  const fUnknown = await remote("working");
  try {
    fUnknown.data.read.text = screen(
      "• Private update.\n\n• Waiting for private approval (12s • esc to interrupt)\n  └ private",
      false,
    );
    await fUnknown.ask();
    for (const frame of fUnknown.frames) expect(frame).toMatchObject({ text: "", command: "" });
  } finally { await fUnknown.close(); }
});

test.each([
  ["▸ Worked for 2m 13s • 7:45 PM\n\n• The fix is ready.\n  It passed.\n\n\n  Private /path paragraph\n  password private\n\n  https://example.org/private", ""],
  ["• First update\n\n    ▸ Ran 6 commands\n\n▸ Worked for 2m 13s • 7:45 PM\n\n• The fix is ready.\n  It passed.", "6 commands"],
])("idle Codex after a Worked-for divider shows the first answer paragraph %#", async (body, command) => {
  const f = await remote("idle");
  try {
    f.data.read.text = screen(body, false).replace("  gpt-5 · 70% left", status);
    await f.ask();
    expect(f.frames).toMatchObject([{ text: "The fix is ready. It passed.", command }]);
  } finally { await f.close(); }
});

test("a tool group can stand alone without reviving the previous prompt", async () => {
  const f = await remote();
  try {
    f.data.read.text = screen("• Previous answer\n\n› New request\n\n    ▸ 3 tool calls · Running cd private");
    await f.ask();
    expect(f.frames).toMatchObject([{ prompt: "New request", text: "", command: "3 tool calls" }]);
  } finally { await f.close(); }
});

test("visible Codex fallback filters secret prompts while keeping safe replies", async () => {
  const f = await remote();
  try {
    f.data.read.text = screen(update, true).replace("› Check the desk", "› Check key sk-secret");
    await f.ask();
    expect(f.frames).toEqual([{ type: "desk.preview", id: "desk-1", agent_key: f.agent_key,
      text: "I’m checking the monitor refresh.", command: "git diff", work: { steps: ["Reviewing changes"] } }]);
  } finally { await f.close(); }
});

test.each([
  screen("• Previous answer\n\n› New request"), screen("• Key:\n  ghp_private"), screen("• Thinking (private)\n  └ private"),
  screen("$ echo private\n• Fake output"), screen("• Error: private"), screen("• Private", false),
  screen("• Private").replace("› Check the desk", ""), screen("• Private").replace("› Private draft", ""),
  screen("• Private\n  └ output\n    ▸ 5 tool calls · Ran git diff"), screen("• Private\n\n" + "\n".repeat(120)),
  screen("• Private\n\n› Another request\n  • Private continuation"), screen("• Private\u001b[31m"),
  screen("• Ran git diff -- private"), screen("• Thinking about private details"), screen("• Error loading private"),
  screen("• Private\n\n    ▸ Ran 123456 commands"), screen("    ▸ 0 tool calls · Viewed image"),
  screen("    ▸ 9 tool calls · Viewed"), screen("    ▸ 9 tool calls · Unknown image"),
  screen("• Private").replace("  gpt-5", "  • draft\n  gpt-5"),
  screen("• Private").replace("  gpt-5", "  one\n  two\n  gpt-5"), screen("• Private\n\n  └ private output"),
  screen("▸ Worked for private\n\n• Private", false), screen("• Private").replace("• Working (", "• Working on ("),
])("ambiguous screens, earlier replies and unsafe content never reach the desk %#", async value => {
  const f = await remote();
  try {
    f.data.read.text = value;
    await f.ask();
    expect(f.paths.some(path => path.includes("/pane/read"))).toBeTrue();
    for (const frame of f.frames) expect(frame).toMatchObject({ text: "", command: "" });
  } finally { await f.close(); }
});

test.each(["revision", "changed_at", "session", "terminal", "tab", "lifetime", "status", "foreground", "refusal", "helper",
  "pane_id", "workspace_id", "format", "source", "truncated", "read revision", "read tab"])("discard mismatched visible %s", async change => {
  const f = await remote();
  try {
    f.data.during = () => {
      switch (change) {
        case "revision": f.pane.revision++; break;
        case "changed_at": f.pane.changed_at = 200; break;
        case "session": f.pane.agent_session = snapshot([{ pane: "a", conversation: "new", status: "working" }], 7).panes[0]!.agent_session; break;
        case "terminal": f.pane.terminal_id = "new"; break;
        case "tab": f.pane.tab_id = "new"; break;
        case "lifetime": f.current.herdr_lifetime = "new"; break;
        case "status": f.pane.agent_status = "idle"; break;
        case "foreground": f.pane.agent = "bash"; break;
        case "refusal": f.data.refused = true; break;
        case "helper": f.pane.parent_pane_id = "parent"; break;
        case "truncated": f.data.read.truncated = true; break;
        case "read revision": f.data.read.revision++; break;
        case "read tab": f.data.read.tab_id = "new"; break;
        case "pane_id": case "workspace_id": case "format": case "source": f.data.read[change] = "other"; break;
      }
    };
    await f.ask();
    expect(f.paths.some(path => path.includes("/pane/read"))).toBeTrue();
    expect(f.frames).toEqual([]);
  } finally { await f.close(); }
});

test("scrolled Codex may read SDK history but never the visible fallback", async () => {
  const f = await remote();
  try {
    f.pane.scroll = { offset_from_bottom: 1, max_offset_from_bottom: 2, viewport_rows: 120 };
    await f.ask();
    expect(f.paths.some(path => path.includes("/pane/read"))).toBeFalse();
    expect(f.frames).toEqual([]);
  } finally { await f.close(); }
});

test.each(["refused", "shell", "missing agent", "old turn", "new host", "moved", "failed", "restore", "duplicate"])("do not read an unverified %s", async change => {
  const f = await remote();
  try {
    switch (change) {
      case "refused": f.data.refused = true; break;
      case "shell": f.pane.agent = "bash"; break;
      case "missing agent": f.pane.agent = null; break;
      case "old turn": f.pane.revision--; break;
      case "new host": f.current.herdr_lifetime = "new"; break;
      case "moved": f.pane.tab_id = "new"; break;
      case "failed": f.pane.turn_failed = true; break;
      case "restore": f.pane.restore_error = "failed"; break;
      case "duplicate": f.current.panes.push(f.pane); break;
    }
    await f.ask();
    expect(f.paths.some(path => path.includes("/pane/"))).toBeFalse();
    expect(f.frames).toEqual([]);
  } finally { await f.close(); }
});
