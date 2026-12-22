import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { deskPreviews } from "../../src/ovis/preview";
import { startFakeOvis } from "../fake-ovis";

const ts = "2026-01-01T00:00:05Z";
const promptText = "Check the layout";
const prompt = { role: "user", ts, parts: [{ kind: "text", text: promptText }] };
const userTurn = (value: string) => ({ role: "user", ts, parts: [{ kind: "text", text: value }] });
const assistant = (...parts: unknown[]) => ({ role: "assistant", ts, parts });
const text = (text: string) => ({ kind: "text", phase: "commentary", text });
const tool = (input: string, name = "Bash") => ({ kind: "tool", name, input, summary: "private", output: "private" });
const page = (...parts: unknown[]) => ({ source: "codex-transcript", turns: [prompt, assistant(...parts)] });

async function fixture(read: (pane: string) => unknown, status: "idle" | "working" | "blocked" = "idle") {
  const roster = ["a", "b", "c", "d", "e", "helper"].map(pane => ({ pane, conversation: pane, status,
    changed_at: Date.parse(ts) - 1000, ...(pane === "helper" && { parent_pane_id: "a" }) }));
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster },
    { at_ms: 1, roster: [{ ...roster[0]!, conversation: "replacement" }] }] });
  const paths: string[] = [];
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    paths.push(url.pathname + url.search);
    if (url.pathname === "/api/pane/conversation") return Response.json(await read(url.searchParams.get("pane_id")!));
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  paths.length = 0;
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  return { paths, frames, owner, host, world,
    ask: (pane: string) => request({ id: pane, agent_key: `conv:local:${pane}` }),
    async close() { owner.abort(); await host.close(); } };
}

test("up to four leads get only their own latest commentary and allowlisted action, without a terminal", async () => {
  const f = await fixture(pane => page(text("Earlier"), { kind: "thinking", text: "private" },
    text(`\x1b[33mChecking\u202e\n${pane}`), { kind: "shell", command: "private" },
    pane === "a" ? tool('{"cmd":"git diff -- private"}', "exec_command") : tool("bun test private")));
  try {
    await f.ask("helper");
    expect(f.paths).toEqual([]);
    await Promise.all([f.ask("a"), f.ask("b"), f.ask("a"), f.ask("c"), f.ask("d"), f.ask("e")]);
    await f.ask("e");
    expect(f.frames).toHaveLength(4);
    for (const id of ["a", "b", "c", "d"]) expect(f.frames).toContainEqual({ type: "desk.preview", id, agent_key: `conv:local:${id}`,
      prompt: promptText, text: `Checking ${id}`, command: id === "a" ? "git diff" : "bun test" });
    expect(f.paths.filter(p => p.includes("conversation")).sort()).toEqual([
      "/api/pane/conversation?pane_id=a&prompts=2", "/api/pane/conversation?pane_id=b&prompts=2",
      "/api/pane/conversation?pane_id=c&prompts=2", "/api/pane/conversation?pane_id=d&prompts=2"]);
    expect(f.paths.every(p => p.includes("session/passive") || p.includes("conversation"))).toBeTrue();
  } finally { await f.close(); }
});

test.each([
  ["x".repeat(520), "x".repeat(520)],
  ["x".repeat(521), "x".repeat(517) + "…"],
  ["x".repeat(519) + "\ud800", "x".repeat(519)],
  ["x".repeat(519) + "😀", "x".repeat(517) + "…"],
  ["x".repeat(518) + " 😀", "x".repeat(517) + "…"],
  ["x".repeat(516) + "😀end", "x".repeat(516) + "…"],
])("desk previews keep 520 UTF-16 units and clip without lone surrogates %#", async (input, expected) => {
  const f = await fixture(() => page(text(input)));
  try {
    await f.ask("a");
    expect(f.frames).toMatchObject([{ text: expected }]);
  } finally { await f.close(); }
});

test.each([
  [{ ...page(), turns: [assistant(text("unattributed"), tool("git diff"))] }, { text: "", command: "" }],
  [page(tool("private", "Tool output"), { ...text("private"), phase: "reasoning" }), { prompt: promptText, text: "", command: "" }],
  [page({ kind: "thinking", text: "private" }, { kind: "shell", command: "git diff" }, tool("git diff", "Read")), { prompt: promptText, text: "", command: "" }],
  [page({ ...text("Retry succeeded."), failed: true }, { ...tool("git diff"), error: true }), { prompt: promptText, text: "", command: "" }],
])("ignore unattributed replies, reasoning, raw tool data and failed parts %#", async (response, expected) => {
  const f = await fixture(() => response);
  try {
    await f.ask("a");
    expect(f.frames).toEqual([{ type: "desk.preview", id: "a", agent_key: "conv:local:a", ...expected }]);
  } finally { await f.close(); }
});

test.each([
  ["exec", '{"command":"git diff -- private"}', "git diff"],
  ["functions.exec", '{"cmd":"bun test private"}', "bun test"],
  ["functions.apply_patch", "private patch", "Edit file"],
  ["Read", '{"file_path":"private"}', "Read file"],
  ["web_search", "private query", "Web search"],
] as const)("keep safe activity across a grouped reply: %s", async (name, input, command) => {
  const f = await fixture(() => ({ source: "codex-transcript", turns: [
    prompt, assistant(text("Previous reply"), tool("git log")), prompt,
    assistant(tool(input, name), text("Earlier update")),
    assistant({ ...text("The checks passed.\n[Results](https://example.org/private)"), phase: "final_answer" },
      text("Key sk-private"), tool("private", "unknown"), { ...tool("git push"), state: "error" }),
  ] }));
  try {
    await f.ask("a");
    expect(f.frames).toEqual([{ type: "desk.preview", id: "a", agent_key: "conv:local:a", prompt: promptText, text: "The checks passed.", command }]);
  } finally { await f.close(); }
});

test.each([
  [[prompt], "Old", ""],
  [[prompt, assistant(text("secret"))], "secret", ""],
  [[prompt, { ...assistant(tool("git diff -- private")), ts: null }], "Old", "git diff"],
  [[prompt, assistant(...Array(64).fill(tool("git status")))], "Old", "git status"],
  [[prompt, { ...assistant(text("Here is the fix.\nIt works.\n\nDetails at /private/path")), ts: null }], "Here is the fix. It works. Details at /private/path", ""],
  [[prompt, assistant(tool("git diff-private"), tool("bun test; echo private"), tool("git private"), tool("echo private"))], "Old", "4 tool calls"],
  [[], "Old", ""],
] as const)("a new turn replaces only the fields it supplies %#", async (tail, reply, command) => {
  const f = await fixture(() => ({ source: "codex-transcript", turns: [prompt,
    { ...assistant(text("Old"), tool("git log")), ts: "2025-12-31T23:00:00Z" }, ...tail] }),
    tail.length ? "idle" : "working");
  try {
    await f.ask("a");
    expect(f.frames).toMatchObject([{ text: reply, command }]);
  } finally { await f.close(); }
});

test.each(["scrollback", "claude-transcript"])("ignore a mismatched %s page instead of refreshing the desk", async source => {
  const f = await fixture(() => ({ ...page(text("Other program")), source }));
  try {
    await f.ask("a");
    expect(f.frames).toEqual([]);
  } finally { await f.close(); }
});

test("an equivalent roster refresh does not cancel the pending native preview", async () => {
  const f = await fixture(() => {
    f.world.agents = structuredClone(f.world.agents);
    return page(text("The refresh is safe."));
  });
  try {
    await f.ask("a");
    expect(f.frames).toMatchObject([{ text: "The refresh is safe." }]);
  } finally { await f.close(); }
});

test("drop outstanding reads on passive, disconnect, terminal, turn, and away changes", async () => {
  for (const reason of ["passive", "disconnect", "terminal", "turn", "away"] as const) {
    const f = await fixture(() => {
      const a = f.world.agents["conv:local:a"]!;
      if (reason === "passive") f.host.advance(1);
      if (reason === "disconnect") f.owner.abort();
      if (reason === "terminal") f.world.agents[a.key] = { ...a, terminalId: "new" };
      if (reason === "turn") f.world.agents[a.key] = { ...a, changedAt: Date.parse(ts) + 5000 };
      if (reason === "away") f.world.agents[a.key] = { ...a, freshness: "away" };
      return page(text("Old desk"));
    });
    try {
      await f.ask("a");
      expect(f.paths.some(p => p.includes("conversation"))).toBeTrue();
      expect(f.frames).toEqual([]);
    } finally { await f.close(); }
  }
});

test("live terminal repaints and metadata ticks do not drop native transcript previews", async () => {
  const f = await fixture(() => {
    const a = f.world.agents["conv:local:a"]!;
    f.world.agents[a.key] = { ...a, contextPercent: 48, backgroundTasks: 2, plan: { done: 2, total: 4, current: "Verify" } };
    return page(text("Updated src/preview.ts -> fixed on/off handling for conversation-watch-detached."));
  });
  try {
    const a = f.world.agents["conv:local:a"]!;
    // Simulate terminal revision advancing on the host after the initial snapshot.
    f.world.agents[a.key] = { ...a, previewRevision: 0 };
    await f.ask("a");
    expect(f.frames).toEqual([{
      type: "desk.preview", id: "a", agent_key: "conv:local:a",
      prompt: promptText,
      text: "Updated src/preview.ts -> fixed on/off handling for conversation-watch-detached.",
      command: "",
    }]);
  } finally { await f.close(); }
});

test("prose keeps inline link labels and clips long coding replies after joining paragraphs", async () => {
  const opening = "Done. Fixed [preview.ts](file:///private/repo/preview.ts) for @ovis/sdk (3/4 checks, timeout=5000) and reduced latency.";
  const longBody = `${opening}\n\n${"Detail line.\n".repeat(900)}`;
  const f = await fixture(() => ({
    source: "codex-transcript",
    turns: [prompt, assistant({ kind: "text", phase: "final_answer", text: longBody })],
  }));
  try {
    await f.ask("a");
    const expected = (`Done. Fixed preview.ts for @ovis/sdk (3/4 checks, timeout=5000) and reduced latency. ${"Detail line. ".repeat(50)}`).slice(0, 517).trimEnd() + "…";
    expect(f.frames).toEqual([{
      type: "desk.preview", id: "a", agent_key: "conv:local:a",
      prompt: promptText,
      text: expected,
      command: "",
    }]);
    expect(JSON.stringify(f.frames)).not.toContain("private");
  } finally { await f.close(); }
});

test.each([
  [
    "First short paragraph.\n\nSecond paragraph explains why.\n\nThird paragraph asks a question?",
    "First short paragraph. Second paragraph explains why. Third paragraph asks a question?",
  ],
  ["https://example.org\n\nThe fix is ready.", "The fix is ready."],
  ["```ts\nconst value = 1\n```\n\nThe fix is ready.", ""],
  ["    const value = 1\n\nThe fix is ready.", ""],
  [">     const value = 1\n\nThe fix is ready.", ""],
  ["Key sk-example\n\nThe fix is ready.", ""],
  [
    "Merged the screen update.\n\nhttps://example.org/private/pull/220\n\nNext update is running.",
    "Merged the screen update. Next update is running.",
  ],
  [
    "First paragraph.\n\n```ts\nconst secret = 1\n```\n\nThird paragraph after code.",
    "First paragraph.",
  ],
  [
    "First paragraph.\n\nDetails at /home/user/app\n\nThird paragraph after path.",
    "First paragraph. Details at /home/user/app Third paragraph after path.",
  ],
  [
    `Short opening.\n\n${"safe words ".repeat(40)}Key sk-secret\n\nThird paragraph.`,
    "Short opening.",
  ],
  [
    `Short opening.\n\n${"a".repeat(70000)}\n\nThird paragraph.`,
    "Short opening.",
  ],
])("prose joins consecutive safe paragraphs up to 520 chars and stops before unsafe blocks %#", async (input, expected) => {
  const f = await fixture(() => page(text(input)));
  try {
    await f.ask("a");
    expect(f.frames).toMatchObject([{ text: expected }]);
    expect(JSON.stringify(f.frames)).not.toContain("private");
    expect(JSON.stringify(f.frames)).not.toContain("secret");
  } finally { await f.close(); }
});

test.each([
  "Rotated the token, secret, cookie and password.",
  "Check the bearer credential, API key, PIN, passcode and verification code.",
  "Build 915207 costs $5 with TIMEOUT=5000.",
  "See /home/user/app and https://example.org or contact alex@buildbox and dev@example.org.",
  "Check `C:\\Users\\alex\\config.json` and ~/notes.md.",
  "Deployed abcdefabcdefabcdefabcdefabcdefab to Asia.",
  "Release abcdefghijklmnopqrstuvwxyz123 is live.",
  "Error: retry succeeded",
  "Failed: 0 tests",
  "Thinking: try the fallback.",
  "Reasoning: fewer dependencies.",
  "Working: all checks passed.",
  "Tool output looks clean",
])("desk shows ordinary assistant prose: %s", async reply => {
  const f = await fixture(() => page(text(reply)));
  try {
    await f.ask("a");
    expect(f.frames).toMatchObject([{ text: reply }]);
  } finally { await f.close(); }
});

test.each([
  "Key sk-example",
  "Pushed ghp_example",
  "Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig",
  "-----BEGIN PRIVATE KEY-----",
  "Check postgres://user:pass@host/db for errors.",
  `Helpful words ${"for you ".repeat(42)}ghp_example\n\nPublic.`,
  "~~~ts\nconst value = 1\n~~~",
  "```\nM billing/payroll.csv\n?? notes.txt\n```",
  "```sh\nM billing/payroll.csv\n\nM other.csv\n```",
  "````markdown\n```sh\nM billing/payroll.csv\n```\n````",
  "```\n    ```\nM billing/payroll.csv\n```",
  "    M billing/payroll.csv\n    ?? notes.txt",
  "\tM billing/payroll.csv\n\t?? notes.txt",
  " \tM config/report.csv",
  ">     M billing/payroll.csv",
  "> ```sh\n> M billing/payroll.csv\n> ```",
  "```\n> ```\nM docs/example.md\n```",
  "- Changes:\n    ```\n  M billing/payroll.csv\n    ```",
])("reject opening paragraphs with credential literals or code blocks before clipping %#", async unsafe => {
  const f = await fixture(() => page(text(unsafe)));
  try {
    await f.ask("a");
    expect(f.frames).toEqual([{ type: "desk.preview", id: "a", agent_key: "conv:local:a", prompt: promptText, text: "", command: "" }]);
  } finally { await f.close(); }
});

test("prose allows relative paths and ordinary coding codes in replies", async () => {
  const f = await fixture(() => page(text("Updated `src/main.ts` for status code 304 and exit code 1 after login redirect.\n \tM config/report.csv")));
  try {
    await f.ask("a");
    expect(f.frames).toEqual([{
      type: "desk.preview", id: "a", agent_key: "conv:local:a",
      prompt: promptText,
      text: "Updated `src/main.ts` for status code 304 and exit code 1 after login redirect.",
      command: "",
    }]);
  } finally { await f.close(); }
});

test("runtime turns and trailing thinking or skill parts preserve final answers across all harnesses", async () => {
  for (const [agent, source] of [
    ["dsh-tui", "dsh-transcript"],
    ["prime-agent", "pi-transcript"],
    ["kimi-code", "kimi-transcript"],
    ["qwen", "qwen-transcript"],
    ["future-harness", "future-harness-transcript"],
  ] as const) {
    const roster = [{ pane: "p1", conversation: "c1", agent, status: "done" as const, changed_at: Date.parse(ts) - 1000 }];
    const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
    const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
      const url = new URL(String(input));
      if (url.pathname === "/api/pane/conversation") {
        return Response.json({
          source, history_id: `h-${agent}`,
          turns: [
            prompt,
            assistant(
              { kind: "text", phase: "final_answer", text: `Ready from ${agent}.` },
              { kind: "thinking", text: "private reflection" },
              { kind: "skill", skill: { name: "audit", evidence: "invocation", status: "loaded" } },
            ),
            { role: "user", ts, parts: [{ kind: "compact", text: "compacted" }] },
          ],
        });
      }
      return fetch(input, init);
    }, { preconnect: fetch.preconnect });
    const config = { url: host.url, fetchImpl };
    const initial = new AbortController();
    let world = emptyWorld();
    await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
      world = reduce(world, event).model;
      initial.abort();
    }, () => {}, undefined, config);
    const owner = new AbortController();
    const frames: unknown[] = [];
    const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
    try {
      expect(world.agents["conv:local:c1"]?.capabilities.reply_final).toBeTrue();
      await request({ id: `id-${agent}`, agent_key: "conv:local:c1" });
      expect(frames).toMatchObject([{
        type: "desk.preview", id: `id-${agent}`, agent_key: "conv:local:c1",
        text: `Ready from ${agent}.`, final: true,
      }]);
    } finally { owner.abort(); await host.close(); }
  }
});

test("reuses ETag 304 on unchanged refreshes and settles unflushed done replies on activity wakeup", async () => {
  const roster = [{ pane: "p1", conversation: "c1", agent: "claude", status: "done" as const, changed_at: Date.parse(ts) - 1000 }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  let reads = 0, notModified = 0;
  const seenEtags: (string | null)[] = [];
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname === "/api/pane/conversation") {
      reads++;
      const headers = new Headers(init?.headers);
      const ifNoneMatch = headers.get("if-none-match");
      seenEtags.push(ifNoneMatch);
      if (reads === 1) {
        return Response.json({
          source: "claude-transcript", history_id: "h-claude",
          turns: [prompt, assistant({ kind: "text", phase: "commentary", text: "Almost done." })],
        }, { headers: { etag: 'W/"v1"' } });
      }
      if (ifNoneMatch === 'W/"v2"') {
        notModified++;
        return new Response(null, { status: 304, headers: { etag: 'W/"v2"' } });
      }
      return Response.json({
        source: "claude-transcript", history_id: "h-claude",
        turns: [prompt, assistant({ kind: "text", phase: "final_answer", text: "Flushed final reply." })],
      }, { headers: { etag: 'W/"v2"' } });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  const key = Object.keys(world.agents)[0]!;
  try {
    const first = request({ id: "done-1", agent_key: key });
    setTimeout(() => request.notify(key), 30);
    await first;
    expect(frames).toMatchObject([{ type: "desk.preview", id: "done-1", text: "Flushed final reply.", final: true }]);
    await request({ id: "done-2", agent_key: key });
    expect(notModified).toBe(1);
    expect(seenEtags.at(-1)).toBe('W/"v2"');
    expect(frames).toHaveLength(2);
    expect(frames[1]).toMatchObject({ type: "desk.preview", id: "done-2", text: "Flushed final reply.", final: true });
  } finally { owner.abort(); await host.close(); }
});

test("a Finished request replaces an in-flight working read instead of being dropped", async () => {
  const roster = [{ pane: "a", conversation: "a", status: "working" as const, changed_at: Date.parse(ts) - 1000 }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster },
    { at_ms: 1, roster: [{ ...roster[0]!, status: "done" as const, finish_id: 1, changed_at: Date.parse(ts) }] }] });
  const hold = Promise.withResolvers<void>();
  let calls = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname === "/api/pane/conversation") {
      calls++;
      if (calls === 1) {
        await Promise.race([hold.promise, new Promise<void>(resolve => init?.signal?.addEventListener("abort", () => resolve(), { once: true }))]);
        return Response.json(page(text("Still working.")));
      }
      return Response.json({
        source: "codex-transcript", history_id: "h-a",
        turns: [prompt, assistant({ kind: "text", phase: "final_answer", text: "All done." })],
      });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  try {
    const workingRead = request({ id: "work-1", agent_key: "conv:local:a" });
    for (let i = 0; i < 50 && calls === 0; i++) await Bun.sleep(5);
    expect(calls).toBe(1);
    host.advance(1);
    const prev = world.agents["conv:local:a"]!;
    world = { ...world, agents: { ...world.agents, "conv:local:a": { ...prev, attention: "done",
      changedAt: Date.parse(ts), finish: { pc: "local", pane: "a", epoch: "shift", id: 1 } } } };
    const doneRead = request({ id: "done-1", agent_key: "conv:local:a" });
    hold.resolve();
    await Promise.all([workingRead, doneRead]);
    expect(frames).toMatchObject([{ type: "desk.preview", id: "done-1", agent_key: "conv:local:a", text: "All done.", final: true }]);
  } finally { owner.abort(); await host.close(); }
});

test("queues the next preload batch instead of dropping it when slow remote reads are still in flight", async () => {
  const f = await fixture(async pane => {
    await Bun.sleep(1200);
    return page(text(`Slow reply ${pane}`));
  });
  try {
    const batch1 = Promise.all([f.ask("a"), f.ask("b"), f.ask("c"), f.ask("d")]);
    await Bun.sleep(1000);
    const batch2 = f.ask("e");
    await Promise.all([batch1, batch2]);
    expect(f.frames).toHaveLength(5);
    expect(f.frames).toContainEqual({ type: "desk.preview", id: "e", agent_key: "conv:local:e", prompt: promptText, text: "Slow reply e", command: "" });
  } finally { await f.close(); }
});

test("withholds final and retries when a done transcript still reports working or thinking activity", async () => {
  const roster = [{ pane: "p1", conversation: "c1", agent: "agy", status: "done" as const, changed_at: Date.parse(ts) - 1000 }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  let reads = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname === "/api/pane/conversation") {
      reads++;
      if (reads === 1) {
        return Response.json({
          source: "agy-transcript", history_id: "h-agy", activity: "working",
          turns: [prompt, assistant({ kind: "text", text: "Partial update." }, { kind: "thinking", text: "still thinking" })],
        });
      }
      return Response.json({
        source: "agy-transcript", history_id: "h-agy", activity: "idle",
        turns: [prompt, assistant({ kind: "text", text: "Final agy answer." })],
      });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  const key = Object.keys(world.agents)[0]!;
  try {
    const done = request({ id: "agy-done", agent_key: key });
    setTimeout(() => request.notify(key), 30);
    await done;
    expect(reads).toBe(2);
    expect(frames).toMatchObject([{ type: "desk.preview", id: "agy-done", text: "Final agy answer.", final: true }]);
  } finally { owner.abort(); await host.close(); }
});

test.each([
  { kind: "notice", text: "bg job exited 0", source: "async-result" },
  { kind: "task_result", tasks: [] },
])("runtime %p starts a new exchange, withholding final on older replies and retrying until answered", async trigger => {
  const roster = [{ pane: "p1", conversation: "c1", agent: "pi", status: "done" as const, changed_at: Date.parse(ts) - 1000 }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  let reads = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname === "/api/pane/conversation") {
      reads++;
      const base = [prompt, assistant({ kind: "text", text: "The earlier build passed." }), { role: "user", ts, parts: [trigger] }];
      if (reads === 1) return Response.json({ source: "pi-transcript", history_id: "h-pi", turns: base });
      return Response.json({
        source: "pi-transcript", history_id: "h-pi",
        turns: [...base, assistant({ kind: "text", text: "Handled the background result." })],
      });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  const key = Object.keys(world.agents)[0]!;
  try {
    const done = request({ id: "pi-done", agent_key: key });
    setTimeout(() => request.notify(key), 30);
    await done;
    expect(reads).toBe(2);
    expect(frames).toMatchObject([{ type: "desk.preview", id: "pi-done", text: "Handled the background result.", final: true }]);
  } finally { owner.abort(); await host.close(); }
});

test("retries Finished when a trailing compact follows an unanswered notice", async () => {
  const roster = [{ pane: "p1", conversation: "c1", agent: "pi", status: "done" as const, changed_at: Date.parse(ts) - 1000 }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  let reads = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname === "/api/pane/conversation") {
      reads++;
      const base = [
        prompt,
        assistant({ kind: "text", text: "The earlier build passed." }),
        { role: "user", ts, parts: [{ kind: "notice", text: "bg job exited 0", source: "async-result" }] },
        { role: "user", ts, parts: [{ kind: "compact", text: "compacted" }] },
      ];
      if (reads === 1) return Response.json({ source: "pi-transcript", history_id: "h-pi", turns: base });
      return Response.json({
        source: "pi-transcript", history_id: "h-pi",
        turns: [...base, assistant({ kind: "text", text: "Answered after compaction." })],
      });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  const key = Object.keys(world.agents)[0]!;
  try {
    const done = request({ id: "pi-compact", agent_key: key });
    setTimeout(() => request.notify(key), 30);
    await done;
    expect(reads).toBe(2);
    expect(frames).toMatchObject([{ type: "desk.preview", id: "pi-compact", text: "Answered after compaction.", final: true }]);
  } finally { owner.abort(); await host.close(); }
});

test("retries Finished on 503 conversation_read_pending without emitting unverified frames", async () => {
  const roster = [{ pane: "p1", conversation: "c1", agent: "agy", status: "done" as const, changed_at: Date.parse(ts) - 1000 }];
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  let reads = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname === "/api/pane/conversation") {
      reads++;
      if (reads === 1) {
        return Response.json({ error: { code: "conversation_read_pending" } }, { status: 503 });
      }
      return Response.json({
        source: "agy-transcript", history_id: "h-agy",
        turns: [prompt, assistant({ kind: "text", text: "Ready after 503 pending." })],
      });
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  const key = Object.keys(world.agents)[0]!;
  try {
    const done = request({ id: "agy-503", agent_key: key });
    setTimeout(() => request.notify(key), 30);
    await done;
    expect(reads).toBe(2);
    expect(frames).toMatchObject([{ type: "desk.preview", id: "agy-503", text: "Ready after 503 pending.", final: true }]);
  } finally { owner.abort(); await host.close(); }
});

test("remote 2-second preview reads succeed and coalesce concurrent session-list checks without reusing pre-read snapshots", async () => {
  const roster = ["a", "b", "c", "d"].map(pane => ({ pane, conversation: pane, status: "working" as const, changed_at: Date.parse(ts) - 1000 }));
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  let passiveCalls = 0;
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (url.pathname.includes("session/passive")) {
      passiveCalls++;
      await Bun.sleep(550);
      return fetch(input, init);
    }
    if (url.pathname === "/api/pane/conversation") {
      await Bun.sleep(850);
      return Response.json(page(text(`Remote ${url.searchParams.get("pane_id")}`)));
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(3000)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  passiveCalls = 0;
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  try {
    await Promise.all(["a", "b", "c", "d"].map(id => request({ id, agent_key: `conv:local:${id}` })));
    expect(frames).toHaveLength(4);
    for (const id of ["a", "b", "c", "d"]) {
      expect(frames).toContainEqual({ type: "desk.preview", id, agent_key: `conv:local:${id}`, prompt: promptText, text: `Remote ${id}`, command: "", work: { since: Date.parse(ts), steps: [] } });
    }
    // 4 concurrent before-checks coalesce to 1; each post-read check hits the host after its conversation read.
    expect(passiveCalls).toBeGreaterThanOrEqual(2);
    expect(passiveCalls).toBeLessThanOrEqual(5);
  } finally { owner.abort(); await host.close(); }
});

test("post-read checks never reuse a snapshot started before their read finishes, and aborting one shared waiter leaves the other running", async () => {
  const roster = ["a", "b"].map(pane => ({ pane, conversation: pane, status: "working" as const, changed_at: Date.parse(ts) - 1000 }));
  const host = await startFakeOvis({ runtime: "hc", steps: [{ at_ms: 0, roster }] });
  let passiveSeq = 0;
  let bConvResolvedAt = 0;
  const passiveStartedAt: number[] = [];
  const holdPassive2 = Promise.withResolvers<void>();
  const holdConvB = Promise.withResolvers<void>();
  let phase: "setup" | "stagger" | "cancel" = "setup";
  let passive1Aborted = false;
  const cancelPassiveGate = Promise.withResolvers<void>();
  const fetchImpl = Object.assign(async (input: Parameters<typeof fetch>[0], init?: RequestInit) => {
    const url = new URL(String(input));
    if (phase !== "setup" && url.pathname.includes("session/passive")) {
      const n = ++passiveSeq;
      passiveStartedAt.push(performance.now());
      if (phase === "stagger") {
        if (n === 2) await holdPassive2.promise;
      } else if (phase === "cancel" && n === 1) {
        init?.signal?.addEventListener("abort", () => { passive1Aborted = true; }, { once: true });
        await cancelPassiveGate.promise;
      }
      return fetch(input, init);
    }
    if (phase === "stagger" && url.pathname === "/api/pane/conversation") {
      const pane = url.searchParams.get("pane_id")!;
      if (pane === "b") {
        await holdConvB.promise;
        bConvResolvedAt = performance.now();
      }
      return Response.json(page(text(`Reply ${pane}`)));
    }
    if (phase === "cancel" && url.pathname === "/api/pane/conversation") {
      const pane = url.searchParams.get("pane_id")!;
      return Response.json(page(text(`Cancel test ${pane}`)));
    }
    return fetch(input, init);
  }, { preconnect: fetch.preconnect });
  const config = { url: host.url, fetchImpl };
  const initial = new AbortController();
  let world = emptyWorld();
  await discover(AbortSignal.any([initial.signal, AbortSignal.timeout(1500)]), event => {
    world = reduce(world, event).model;
    initial.abort();
  }, () => {}, undefined, config);
  const owner = new AbortController();
  const frames: unknown[] = [];
  const request = deskPreviews(config, frame => frames.push(frame), owner.signal, () => world);
  try {
    // 1. Staggered post-read check: snapshot #2 starts for A while B's conversation read is still pending.
    // When B finishes its conversation read while #2 is still in flight, B must start snapshot #3 after bConvResolvedAt.
    phase = "stagger";
    const reqA = request({ id: "a-1", agent_key: "conv:local:a" });
    const reqB = request({ id: "b-1", agent_key: "conv:local:b" });
    for (let i = 0; i < 100 && passiveSeq < 2; i++) await Bun.sleep(5);
    expect(passiveSeq).toBe(2); // #1 shared before-check, #2 A's post-read check
    holdConvB.resolve();
    for (let i = 0; i < 100 && passiveSeq < 3; i++) await Bun.sleep(5);
    expect(passiveSeq).toBe(3); // B started a fresh post-read check #3 rather than reusing #2
    expect(passiveStartedAt[2]!).toBeGreaterThanOrEqual(bConvResolvedAt);
    holdPassive2.resolve();
    await Promise.all([reqA, reqB]);
    expect(frames).toHaveLength(2);

    // 2. Cancelling one waiter while two callers share an in-flight before-snapshot must settle waiter A immediately and leave the shared fetch alive for B.
    await Bun.sleep(520); // clear burst window
    phase = "cancel";
    passiveSeq = 0;
    frames.length = 0;
    let aSettled = false;
    let bSettled = false;
    const wA = request({ id: "a-2", agent_key: "conv:local:a" }).finally(() => { aSettled = true; });
    const wB = request({ id: "b-2", agent_key: "conv:local:b" }).finally(() => { bSettled = true; });
    for (let i = 0; i < 100 && passiveSeq < 1; i++) await Bun.sleep(5);
    expect(passiveSeq).toBe(1);
    // Abort waiter A by superseding it with an urgent Finished request while snapshot #1 is still in flight.
    const prevA = world.agents["conv:local:a"]!;
    world = { ...world, agents: { ...world.agents, "conv:local:a": { ...prevA, attention: "done", finish: { pc: "local", pane: "a", epoch: "shift", id: 1 } } } };
    const urgentA = request({ id: "a-done", agent_key: "conv:local:a" });
    for (let i = 0; i < 50 && !aSettled; i++) await Bun.sleep(5);
    expect(aSettled).toBeTrue();
    expect(bSettled).toBeFalse();
    expect(passive1Aborted).toBeFalse();
    cancelPassiveGate.resolve();
    await Promise.all([wA, wB, urgentA]);
    expect(bSettled).toBeTrue();
    expect(frames).toContainEqual({ type: "desk.preview", id: "b-2", agent_key: "conv:local:b", prompt: promptText, text: "Cancel test b", command: "", work: { since: Date.parse(ts), steps: [] } });
  } finally {
    holdPassive2.resolve();
    holdConvB.resolve();
    cancelPassiveGate.resolve();
    owner.abort();
    await host.close();
  }
});

test("desk preview pairs the prompt with the displayed reply, clips to 200 chars, and filters unsafe prompts", async () => {
  const longPrompt = "q".repeat(201);
  const f = await fixture(pane => {
    if (pane === "a") {
      return { source: "codex-transcript", turns: [
        userTurn("Fix auth redirects"),
        { ...assistant(text("Auth redirects are fixed.")), ts: "2025-12-31T23:00:00Z" },
        userTurn("Now inspect CSS"),
        assistant(tool("git diff")),
      ] };
    }
    if (pane === "b") {
      return { source: "codex-transcript", turns: [userTurn("Start the build"), assistant(tool("bun test"))] };
    }
    if (pane === "c") {
      return { source: "codex-transcript", turns: [userTurn("Key sk-secret-token"), assistant(text("Rotated."))] };
    }
    return { source: "codex-transcript", turns: [userTurn(longPrompt), assistant(text("Done."))] };
  });
  try {
    await Promise.all([f.ask("a"), f.ask("b"), f.ask("c"), f.ask("d")]);
    expect(f.frames).toContainEqual({
      type: "desk.preview", id: "a", agent_key: "conv:local:a",
      prompt: "Fix auth redirects", text: "Auth redirects are fixed.", command: "git diff",
    });
    expect(f.frames).toContainEqual({
      type: "desk.preview", id: "b", agent_key: "conv:local:b",
      prompt: "Start the build", text: "", command: "bun test",
    });
    expect(f.frames).toContainEqual({
      type: "desk.preview", id: "c", agent_key: "conv:local:c",
      text: "Rotated.", command: "",
    });
    expect(f.frames).toContainEqual({
      type: "desk.preview", id: "d", agent_key: "conv:local:d",
      prompt: "q".repeat(197) + "…", text: "Done.", command: "",
    });
  } finally { await f.close(); }
});

const work = async (turns: unknown[], status: "working" | "blocked" = "working", extra = {}) => {
  const f = await fixture(() => ({ source: "codex-transcript", turns, ...extra }), status);
  try {
    await f.ask("a");
    return f.frames[0] as { prompt?: string; text: string; work?: { since?: number; steps: string[] } };
  } finally { await f.close(); }
};
const old = [userTurn("Fix auth redirects"), { ...assistant(text("Auth redirects are fixed.")), ts: "2025-12-31T23:00:00Z" }];

test.each(["working", "blocked"] as const)("a %s lead shows only its current request, note and steps", async status => {
  expect(await work([...old, userTurn("Now inspect CSS"), assistant(tool("git diff"))], status))
    .toMatchObject({ prompt: "Now inspect CSS", text: "", work: { since: Date.parse(ts), steps: ["Reviewing changes"] } });
  expect(await work([...old, userTurn("Now inspect CSS"), assistant(text("Reading the styles."), tool("git diff"))], status))
    .toMatchObject({ prompt: "Now inspect CSS", text: "Reading the styles." });
});

test("a long tool run keeps its note and the last three different steps", async () => {
  const frame = await work([prompt, assistant(text("Starting the audit."), ...Array(200).fill(tool("ls src")),
    tool('{"path":"/home/me/app/src/ui/menu.ts"}', "read"), tool('{"path":"/home/me/app/src/ui/menu.ts","edits":[]}', "mcp__custom-tools__edit"),
    tool("bun test", "bash"), tool("bun test ui", "bash"), tool("", "wait"))]);
  expect(frame.text).toBe("Starting the audit.");
  expect(frame.work!.steps).toEqual(["Reading ui/menu.ts", "Editing ui/menu.ts", "Running tests"]);
});

test("a turn split into many messages, or asked with only a picture, still shows itself", async () => {
  const frame = await work([prompt, assistant(text("Starting the audit.")), ...Array(80).fill(assistant(tool("bun test")))]);
  expect(frame).toMatchObject({ prompt: promptText, text: "Starting the audit.", work: { steps: ["Running tests"] } });
  const picture = { role: "user", ts, parts: [{ kind: "image", media_type: "image/png", ref: "r" }] };
  const asked = await work([...old, picture, assistant(tool("bun test"))]);
  expect(asked.prompt).toBeUndefined();
  expect(asked.work!.steps).toEqual(["Running tests"]);
});

test("a runtime notice keeps the typed request, and a secret request never falls back to an older one", async () => {
  const notice = { role: "user", ts: "2026-01-01T00:00:09Z", parts: [{ kind: "notice", text: "bg job exited 0" }] };
  expect(await work([prompt, assistant(text("Waiting.")), notice, assistant(tool("bun test"))]))
    .toMatchObject({ prompt: promptText, text: "", work: { since: Date.parse(notice.ts) } });
  expect((await work([...old, userTurn("Key sk-secret"), assistant(tool("bun test"))])).prompt).toBeUndefined();
});

test("a transcript behind the new turn never shows the last exchange as current, but a blocked lead keeps its question and steps", async () => {
  const behind = [old[0], { ...assistant(tool("git diff"), { kind: "text", text: "Which redirect do you want?" }), ts: "2025-12-31T23:00:00Z" }];
  const frame = await work(behind);
  expect(frame).toMatchObject({ text: "", work: { steps: [] } });
  expect(frame.prompt).toBeUndefined();
  const blocked = await work(behind, "blocked");
  expect(blocked).toMatchObject({ prompt: "Fix auth redirects", text: "Which redirect do you want?", work: { steps: ["Reviewing changes"] } });
});

test("the turn start is corrected for the host's clock", async () => {
  const skewed = await work([prompt, assistant(tool("bun test"))], "working", { server_time: "2026-01-01T00:01:05Z" });
  expect(Math.abs(Date.now() - skewed.work!.since! - 60_000)).toBeLessThan(5000);
  const undated = await work([{ ...prompt, ts: null }, assistant(tool("bun test"))]);
  expect(undated.work).toEqual({ steps: ["Running tests"] });
});

test("resting leads carry no work", async () => {
  const f = await fixture(() => page(tool("bun test")));
  try {
    await f.ask("a");
    expect(f.frames[0]).not.toHaveProperty("work");
  } finally { await f.close(); }
});
