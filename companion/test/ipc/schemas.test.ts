import { expect, test } from "bun:test";
import Ajv from "ajv";

const root = `${import.meta.dir}/../../../contracts/ipc/v1`;

test("retired notebook and subscription frames are no longer valid", async () => {
  const schema = await Bun.file(`${root}/message.schema.json`).json();
  const validate = new Ajv({ strictTypes: true }).compile(schema);
  const path = "Garden/Plan.md";
  const text = "Plant mint";
  for (const frame of [
    { type: "notes.list" },
    { type: "notes.read", path },
    { type: "notes.create", path, text },
    { type: "notes.save", path, text, revision: "a".repeat(64) },
    { type: "notes.result", paths: [path] },
    { type: "usage.read" },
    { type: "usage.report", plans: [] },
  ]) {
    expect(validate({ v: 1, id: "retired-1", ...frame }), frame.type).toBeFalse();
  }
});

test("every v1 frame has a golden example and rejects invalid versions and missing fields", async () => {
  const schema = await Bun.file(`${root}/message.schema.json`).json();
  const examples = await Bun.file(`${root}/golden.json`).json();
  const validate = new Ajv({ strictTypes: true }).compile(schema);
  expect(examples.map((m: { type: string }) => m.type)).toEqual(
    schema.oneOf.map((s: { properties: { type: { const: string } } }) => s.properties.type.const));
  for (const [index, message] of examples.entries()) {
    expect(validate(message), message.type).toBe(true);
    expect(validate({ ...message, v: 2 })).toBe(false);
    for (const key of schema.oneOf[index].required) {
      const copy = { ...message };
      delete copy[key];
      expect(validate(copy), `${message.type}.${key}`).toBe(false);
    }
  }
  const frame = (type: string) => examples.find((m: { type: string }) => m.type === type);
  for (const type of ["send.confirmed", "action.result", "card.state", "voice.transcript", "speech.listen"]) expect(frame(type)).toBeUndefined();
  expect(validate({ ...frame("desk.preview"), text: "x".repeat(520) })).toBeTrue();
  expect(validate({ ...frame("desk.preview"), text: "x".repeat(521) })).toBeFalse();
  expect(validate({ ...frame("desk.preview"), prompt: "x".repeat(200) })).toBeTrue();
  expect(validate({ ...frame("desk.preview"), prompt: "x".repeat(201) })).toBeFalse();
  const working = (work: unknown) => validate({ ...frame("desk.preview"), work });
  expect(working({ since: 1_700_000_000_000, steps: ["Reading a/b.ts", "x".repeat(80), "Running tests"] })).toBeTrue();
  expect(working({ steps: [] })).toBeTrue();
  for (const work of [{}, { steps: ["x".repeat(81)] }, { steps: ["a", "b", "c", "d"] }, { steps: [""] }, { steps: [], extra: 1 }]) {
    expect(working(work)).toBeFalse();
  }
  const withoutPrompt = { ...frame("desk.preview") };
  delete withoutPrompt.prompt;
  expect(validate(withoutPrompt)).toBeTrue();
  expect(validate({ v: 1, type: "speech.stop" })).toBeTrue();
  for (const legacy of [{ agent_key: "desk" }, { pause: true }]) expect(validate({ ...frame("speech.stop"), ...legacy })).toBeFalse();
  expect(frame("voice.reply.text").confirm_id).toBe(`talk-${frame("talk.begin").clip_id}`);
  const broadcast = frame("broadcast.begin");
  expect(broadcast).toBeDefined();
  const stamp = broadcast.targets[0].stamp;
  expect(validate({ ...broadcast, targets: Array.from({ length: 12 }, (_, i) => ({ agent_key: `a-${i}`, stamp })) })).toBeTrue();
  for (const invalid of [
    { extra: 1 }, { clip_id: -1 }, { clip_id: 2 ** 32 }, { targets: [] },
    { targets: Array.from({ length: 13 }, (_, i) => ({ agent_key: `a-${i}`, stamp })) },
    { targets: [{ agent_key: "", stamp }] }, { targets: [{ agent_key: "a", stamp: "short" }] },
    { targets: [{ agent_key: "a", stamp, extra: 1 }] },
  ]) {
    expect(validate({ ...broadcast, ...invalid })).toBeFalse();
  }
  const broadcastDrop = frame("broadcast.drop");
  expect(broadcastDrop).toBeDefined();
  for (const invalid of [{ extra: 1 }, { clip_id: -1 }, { clip_id: 2 ** 32 }, { agent_key: "" }]) {
    expect(validate({ ...broadcastDrop, ...invalid })).toBeFalse();
  }
  const voiceEnd = frame("voice.end");
  expect(validate({ ...voiceEnd, sent: 0, skipped: 12 })).toBeTrue();
  for (const invalid of [{ sent: -1 }, { sent: 13 }, { skipped: -1 }, { skipped: 13 }, { sent: 1.5 }]) {
    expect(validate({ ...voiceEnd, ...invalid })).toBeFalse();
  }
  const replay = frame("speech.replay");
  expect(replay).toBeDefined();
  for (const invalid of [{ extra: 1 }, { agent_key: "" }, { stamp: "short" }, { confirm_id: "" }, { confirm_id: "bad/id" }, { voice: "unknown" }]) {
    expect(validate({ ...replay, ...invalid })).toBeFalse();
  }
  for (const type of ["hire.options", "hire.catalog", "hire.directories", "hire.directory_list", "hire.create", "hire.create_workspace", "hire.result"]) {
    expect(frame(type)).toBeDefined();
    for (const id of ["", 1, "x".repeat(129)]) expect(validate({ ...frame(type), id })).toBeFalse();
  }
  const dirs = frame("hire.directories");
  expect(validate({ v: 1, type: "hire.directories", id: "d", machine_id: "sky" })).toBeTrue();
  expect(validate({ ...dirs, path: "" })).toBeTrue();
  for (const invalid of [{ extra: 1 }, { hidden: true }, { path: "x\n" }, { path: "x".repeat(4097) }]) {
    expect(validate({ ...dirs, ...invalid })).toBeFalse();
  }
  const dirList = frame("hire.directory_list");
  expect(validate({ ...dirList, parent: null })).toBeTrue();
  expect(validate({ v: 1, type: "hire.directory_list", id: "d", path: "", parent: null, home: "", directories: [], truncated: false, error: "not_found" })).toBeTrue();
  for (const invalid of [{ extra: 1 }, { error: "other" }, { directories: ["a/b"] }, { directories: ["a\\b"] }, { directories: [""] }, { directories: ["x\x1b"] }]) {
    expect(validate({ ...dirList, ...invalid })).toBeFalse();
  }
  const create = frame("hire.create");
  for (const invalid of [{ args: [] }, { cwd: "/tmp" }, { label: "New" }, { env: {} }, { first_message: " " }, { first_message: "x\x1b" }]) {
    expect(validate({ ...create, ...invalid })).toBeFalse();
  }
  const createWs = frame("hire.create_workspace");
  expect(validate({ v: 1, type: "hire.create_workspace", id: "w", machine_id: "sky", cwd: "/srv/app", kind: "codex" })).toBeTrue();
  for (const invalid of [
    { workspace_id: "w" }, { args: [] }, { env: {} }, { first_message_connection: "c" },
    { cwd: "" }, { cwd: "   " }, { cwd: "/tmp\n" }, { cwd: "x".repeat(4097) },
    { label: "No longer accepted" },
    { first_message: " " }, { first_message: "x\x1b" },
  ]) {
    expect(validate({ ...createWs, ...invalid })).toBeFalse();
  }
  const result = frame("hire.result");
  for (const field of ["machine_id", "workspace_id", "pane_id", "kind"]) {
    expect(validate({ ...result, [field]: undefined })).toBeFalse();
  }
  expect(validate({ ...result, first_message: "private" })).toBeFalse();
  for (const message_state of ["sent", "queued", "held", "failed", "unknown"]) {
    expect(validate({ ...result, message_state })).toBeTrue();
  }
  expect(validate({ ...result, message_state: "delivered" })).toBeFalse();
  expect(validate({ v: 1, type: "hire.result", id: "a", status: "unknown" })).toBeTrue();
  const dismiss = frame("agent.dismiss");
  expect(dismiss).toBeDefined();
  for (const id of ["", 1, "x".repeat(129), "bad/id"]) expect(validate({ ...dismiss, id })).toBeFalse();
  for (const invalid of [
    { extra: 1 }, { force: true }, { agent_key: "" }, { machine_id: "" }, { machine_id: "bad/pc" },
    { pane_id: "" }, { terminal_id: "" },
  ]) {
    expect(validate({ ...dismiss, ...invalid })).toBeFalse();
  }
  const dismissResult = frame("agent.dismiss.result");
  expect(dismissResult).toBeDefined();
  for (const status of ["closed", "denied", "unavailable", "failed", "unknown"]) {
    expect(validate({ v: 1, type: "agent.dismiss.result", id: "d-1", status })).toBeTrue();
  }
  for (const invalid of [{ extra: 1 }, { message: "raw" }, { status: "started" }, { status: "" }, { id: "" }, { id: "x".repeat(129) }]) {
    expect(validate({ ...dismissResult, ...invalid })).toBeFalse();
  }
  for (const type of ["usage.read", "usage.report"]) {
    expect(frame(type)).toBeDefined();
    for (const id of ["", 1, "x".repeat(129), "bad/id"]) expect(validate({ ...frame(type), id })).toBeFalse();
    expect(validate({ ...frame(type), extra: 1 })).toBeFalse();
  }
  for (const type of ["file.open", "file.info", "file.read", "file.end", "file.close"]) {
    expect(frame(type)).toBeDefined();
    for (const stream_id of [-1, "1", 2 ** 32]) expect(validate({ ...frame(type), stream_id })).toBeFalse();
    expect(validate({ ...frame(type), extra: 1 })).toBeFalse();
  }
  for (const path of ["a.png", "docs/a.png", "./a.ts"]) {
    expect(validate({ ...frame("file.open"), path })).toBeTrue();
    expect(validate({ ...frame("file.info"), path })).toBeFalse();
  }
  for (const path of ["/", "//nas/a.png", "/a\n.png", "../a.png", "src/../a.png", "a\n.png", "~a.png", "host:a.png", "a\\b.png"]) {
    expect(validate({ ...frame("file.open"), path }), path).toBeFalse();
  }
  for (const invalid of [{ kind: "folder" }, { size: -1 }, { name: "" }, { mime: "png" }]) {
    expect(validate({ ...frame("file.info"), ...invalid })).toBeFalse();
  }
  expect(validate({ v: 1, type: "file.end", stream_id: 1 })).toBeTrue();
  for (const error of ["not_found", "denied", "too_large", "offline", "timeout", "failed"]) expect(validate({ ...frame("file.end"), error })).toBeTrue();
  expect(validate({ ...frame("file.end"), error: "/private/place" })).toBeFalse();
  const ambiguous = (candidates?: string[]) => validate({ ...frame("file.end"), error: "ambiguous", ...(candidates && { candidates }) });
  expect(ambiguous(["/a/x.ts", "C:/b/x.ts"])).toBeTrue();
  for (const candidates of [undefined, [], ["x.ts"], Array(11).fill("/x.ts")]) expect(ambiguous(candidates)).toBeFalse();
  expect(validate({ ...frame("file.end"), error: "failed", candidates: ["/x.ts"] })).toBeFalse();
  expect(validate({ ...frame("file.chunk"), seq: 3 })).toBeTrue();
  expect(validate({ ...frame("file.chunk"), format: 3 })).toBeFalse();
  const usage = frame("usage.report");
  const [plan] = usage.plans;
  const [limit] = plan.windows;
  expect(validate({ v: 1, type: "usage.report", id: "u", plans: [], error: "unavailable" })).toBeTrue();
  expect(validate({ ...usage, error: "other" })).toBeFalse();
  expect(validate({ ...usage, plans: Array(33).fill(plan) })).toBeFalse();
  expect(validate({ ...usage, plans: [{ provider: "kimi", windows: [] }] })).toBeTrue();
  for (const invalid of [{ account: "me@example.com" }, { key: "claude:a" }, { read_on: "Sky" }, { provider: "" },
    { plan: "" }, { plan: "x".repeat(41) }, { plan: "a\nb" }, { plan: "me@example.com" }, { problem: "other" }, { age_ms: -1 },
    { windows: Array(17).fill(limit) }]) {
    expect(validate({ ...usage, plans: [{ ...plan, ...invalid }] }), JSON.stringify(invalid)).toBeFalse();
  }
  for (const invalid of [{ kind: "year" }, { used_percent: 101 }, { used_percent: -1 }, { resets_in_ms: -1 },
    { scope: "" }, { scope: "x".repeat(41) }, { resets_at: "2026-01-01T00:00:00Z" }]) {
    expect(validate({ ...usage, plans: [{ ...plan, windows: [{ ...limit, ...invalid }] }] }), JSON.stringify(invalid)).toBeFalse();
  }
  for (const type of ["voices.install", "voices.cancel", "voices.remove"]) {
    expect(validate({ ...frame(type), extra: 1 })).toBeFalse();
  }
  const voices = frame("voices.status");
  for (const state of ["unsupported", "absent", "installing", "installed"]) expect(validate({ ...voices, state })).toBeTrue();
  for (const error of ["network", "checksum", "disk-full", "failed", "remove-failed"]) expect(validate({ ...voices, error })).toBeTrue();
  for (const dictation_missing of ["local", "host", "off"]) expect(validate({ ...voices, dictation_missing })).toBeTrue();
  for (const invalid of [{ extra: 1 }, { state: "ready" }, { received: -1 }, { total: 1.5 }, { error: "" }, { dictation_missing: "whisper" }]) {
    expect(validate({ ...voices, ...invalid }), JSON.stringify(invalid)).toBeFalse();
  }
  const watch = frame("prs.watch");
  expect(watch).toBeDefined();
  expect(validate({ ...watch, rooms: [], paused: true })).toBeTrue();
  for (const invalid of [{ extra: 1 }, { paused: 1 }, { rooms: Array(4).fill(watch.rooms[0]) }, { rooms: [{ machine_id: "a/b", workspace_id: "w" }] },
    { rooms: [{ machine_id: "sky", workspace_id: "" }] }, { rooms: [{ machine_id: "sky" }] },
    { rooms: [{ machine_id: "sky", workspace_id: "w", page: -1 }] }, { rooms: [{ machine_id: "sky", workspace_id: "w", page: 65 }] }]) {
    expect(validate({ ...watch, ...invalid }), JSON.stringify(invalid)).toBeFalse();
  }
  const board = frame("prs.board");
  const [card] = board.cards;
  for (const state of ["ready", "blocked", "waiting", "draft", "merged"]) {
    expect(validate({ ...board, cards: [{ id: card.id, number: 1, title: "A", state, stale: true, full: true, review_requested: true }] })).toBeTrue();
  }
  expect(validate({ v: 1, type: "prs.board", machine_id: "sky", workspace_id: "w", cards: [], more: 0, stale: true, notice: "gh_missing" })).toBeTrue();
  for (const invalid of [{ extra: 1 }, { cards: Array(9).fill(card) }, { more: -1 }, { page: -1 }, { pages: 0 }, { stale: false }, { notice: "gh said no" }]) {
    expect(validate({ ...board, ...invalid }), JSON.stringify(invalid)).toBeFalse();
  }
  for (const invalid of [{ repo: "owner/name" }, { id: "owner/name#1" }, { number: 0 }, { state: "open" }, { reason: "broken" }, { full: false }, { review_requested: false }, { title: "" }, { title: "x".repeat(121) }, { title: "a\nb" }]) {
    expect(validate({ ...board, cards: [{ ...card, ...invalid }] }), JSON.stringify(invalid)).toBeFalse();
  }
  const pick = frame("prs.open");
  expect(validate({ ...pick, full: true })).toBeTrue();
  for (const invalid of [{ repo: "owner/name" }, { full: false }, { id: "bad/id" }, { card_id: "owner/name#1" }, { machine_id: "a/b" }, { workspace_id: "" }]) {
    expect(validate({ ...pick, ...invalid }), JSON.stringify(invalid)).toBeFalse();
  }
  expect(validate({ ...frame("prs.close"), extra: 1 })).toBeFalse();
  const detail = frame("prs.detail");
  expect(validate({ v: 1, type: "prs.detail", id: "a" })).toBeTrue();
  expect(validate({ v: 1, type: "prs.detail", id: "a", failed: true, body: "" })).toBeTrue();
  for (const invalid of [{ repo: "owner/name" }, { full: true }, { reading: false }, { url: "http://github.com/a/b/pull/1" }, { url: "https://example.com/pull/1" },
    { author: "" }, { head: "x".repeat(121) }, { review: "maybe" }, { threads: -1 }, { files: 1.5 }, { body: "x".repeat(6001) }, { body: "a\tb" },
    { review_threads: Array(7).fill(detail.review_threads[0]) }, { review_threads: [{ path: "", body: "x" }] },
    { review_threads: [{ path: "a.ts", body: "x", line: 0 }] }, { review_threads: [{ path: "a.ts", body: "x", comments: 1 }] },
    { checks: { passed: 1 } }, { checks: { ...detail.checks, names: Array(5).fill("lint") } }]) {
    expect(validate({ ...detail, ...invalid }), JSON.stringify(invalid)).toBeFalse();
  }
  for (const type of ["desk.terminal.grid", "desk.terminal.rows"]) {
    const image = [42, 1, -1, 0.5, -0.25, 2, 1, 0, 0, 20, 20];
    expect(validate({ ...frame(type), images: [image] })).toBeTrue();
    expect(validate({ ...frame(type), images: [] })).toBeTrue();
    for (const invalid of [image.slice(1), image.with(0, 2 ** 32), image.with(1, 3), image.with(5, 0), image.with(9, -1)]) {
      expect(validate({ ...frame(type), images: [invalid] })).toBeFalse();
    }
    const defaults = { fg: 0, bg: 0xffffff, cursor: 0x303446 };
    expect(validate({ ...frame(type), defaults })).toBeTrue();
    expect(validate({ ...frame(type), mouse: true, alternate: true })).toBeTrue();
    expect(validate({ ...frame(type), mouse: false, alternate: false })).toBeTrue();
    expect(validate({ ...frame(type), mouse: 1 })).toBeFalse();
    expect(validate({ ...frame(type), alternate: "yes" })).toBeFalse();
    for (const invalid of [{ fg: -1 }, { bg: 0x1000000 }, { cursor: null }, { cursor: undefined }]) {
      expect(validate({ ...frame(type), defaults: { ...defaults, ...invalid } })).toBeFalse();
    }
  }
  const grid = frame("desk.terminal.grid");
  expect(grid.runs).toBeDefined();
  expect(validate({ ...grid, fixed: true })).toBeTrue();
  expect(validate({ ...grid, fixed: "true" })).toBeFalse();
  expect(grid.links).toEqual([[[0, 1, "https://example.com"]]]);
  expect(validate({ v: 1, type: "desk.terminal.grid", agent_key: "term:sky:p", cols: 1, rows: 1,
    cells: [{ text: "A", width: 1, flags: 0, fg: 1, bg: 0 }], cursor: { x: 0, y: 0 }, seq: 1 })).toBeTrue();
  expect(validate({ v: 1, type: "desk.terminal.grid", agent_key: "term:sky:p", cols: 2, rows: 1,
    runs: [[[0, "星", 0x123456, null, 275, 2]]], cursor: { x: 0, y: 0 }, seq: 1 })).toBeTrue();
  expect(validate({ v: 1, type: "desk.terminal.grid", agent_key: "term:sky:p", cols: 1, rows: 1,
    cursor: { x: 0, y: 0 }, seq: 1 })).toBeFalse();
  expect(validate({ ...grid, runs: [[[0, "A", 0, 0, 0, 3]]] })).toBeFalse();
  expect(validate({ ...grid, links: [[], [[0, 5, "http://localhost:3000/a?b=1"]]] })).toBeTrue();
  for (const path of ["/tmp/a b.png", "~/a.png", "C:/a.png", "a.png", "docs/a.png"]) {
    expect(validate({ ...grid, links: [[[0, 5, path, "file"]]] })).toBeTrue();
    expect(validate({ ...grid, links: [[[0, 5, path, "file", 12]]] })).toBeTrue();
  }
  for (const badLink of [
    [[[-1, 1, "https://example.com"]]],
    [[[0, 1, "javascript:alert(1)"]]],
    [[[0, 1, "file:///etc/passwd"]]],
    [[[0, 1, "data:text/html,hi"]]],
    [[[0, 1, "https://example.com/with space"]]],
    [[[0, 1, "https://example.com/\n"]]],
    [[[0, 1, "https://example.com/" + "a".repeat(2040)]]],
    [[[0, 1]]],
    [[[0, 1, "https://example.com", "extra"]]],
    [[[0, 1, "https://example.com", "file"]]],
    [[[0, 1, "/tmp/a.png"]]],
    [[[0, 1, "/", "file"]]],
    [[[0, 1, "//nas/a.png", "file"]]],
    [[[0, 1, "../a.png", "file"]]],
    [[[0, 1, "a.png", "file", 0]]],
    [[[0, 1, "a.png", "file", "12"]]],
    [[[0, 1, "a.png", "file", 12, 4]]],
    [[[0, 1, "https://example.com", "file", 12]]],
    [[[0, 1, "/tmp/a\n.png", "file"]]],
    [[[0, 1, "/" + "a".repeat(2048), "file"]]],
  ]) {
    expect(validate({ ...grid, links: badLink })).toBeFalse();
  }
  const rows = frame("desk.terminal.rows");
  expect(rows.rows[0].runs).toBeDefined();
  expect(rows.rows[0].links).toEqual([[0, 1, "https://example.com"]]);
  expect(validate({ v: 1, type: "desk.terminal.rows", agent_key: "term:sky:p", seq: 2,
    rows: [{ index: 0, cells: [{ text: "B", width: 1, flags: 0, fg: 1, bg: 0 }] }] })).toBeTrue();
  expect(validate({ v: 1, type: "desk.terminal.rows", agent_key: "term:sky:p", seq: 2, cols: 80,
    rows: [{ index: 0, runs: [[0, "B", 1, 0, 0]] }] })).toBeTrue();
  expect(validate({ v: 1, type: "desk.terminal.rows", agent_key: "term:sky:p", seq: 2, cols: 80,
    rows: [{ index: 0, runs: [[0, "B", 1, 0, 0]], links: [] }] })).toBeTrue();
  for (const badRowLinks of [
    [[0, 1, "javascript:void(0)"]],
    [[0, 1, "file:///tmp/x"]],
    [[0, "1", "https://example.com"]],
  ]) {
    expect(validate({ v: 1, type: "desk.terminal.rows", agent_key: "term:sky:p", seq: 2, cols: 80,
      rows: [{ index: 0, runs: [[0, "B", 1, 0, 0]], links: badRowLinks }] })).toBeFalse();
  }
  expect(validate({ v: 1, type: "desk.terminal.rows", agent_key: "term:sky:p", seq: 2,
    rows: [{ index: 0 }] })).toBeFalse();
  for (const type of ["voice.begin", "image.begin", "image.cancel", "image.end"]) {
    expect(frame(type)).toBeDefined();
    for (const clip_id of [-1, 1.2, 2 ** 32]) expect(validate({ ...frame(type), clip_id })).toBeFalse();
    if (type.endsWith(".begin")) expect(validate({ ...frame(type), input_id: "" })).toBeFalse();
  }
  expect(validate({ ...frame("image.end"), error: null })).toBeFalse();
  expect(frame("image.paste")).toBeDefined();
  for (const invalid of [{ format: 3 }, { seq: 1 }, { stream_id: -1 }]) {
    expect(validate({ ...frame("image.paste"), ...invalid })).toBeFalse();
  }
  const state = frame("terminal.state");
  expect(validate({ ...state, input_id: "" })).toBeFalse();
  expect(validate({ ...state, ready: false })).toBeFalse();
  expect(validate({ ...state, ready: false, input_id: "" })).toBeTrue();
  const key = frame("terminal.key");
  expect(validate({ ...key, key: "a", ctrl: true })).toBeTrue();
  for (const invalid of [{ key: "F42" }, { key: "a" }, { key: "" }, { text: "also" }, { key: "\x1b", alt: true },
    { key: "", text: "\r" }, { key: "", text: "a", ctrl: true }, { key: "", text: "\ud800" }]) {
    expect(validate({ ...key, ...invalid })).toBeFalse();
  }
  expect(validate({ ...key, key: "", text: "雪🌠" })).toBeTrue();
  expect(validate({ ...key, key: "d", alt: true })).toBeTrue();
  const wheel = frame("terminal.wheel");
  expect(wheel).toBeDefined();
  expect(validate({ ...wheel, delta: -20, col: 0, row: 0, shift: true, ctrl: false, alt: true })).toBeTrue();
  expect(validate({ ...wheel, delta: 20 })).toBeTrue();
  for (const invalid of [{ delta: 0 }, { delta: 21 }, { delta: -21 }, { delta: 1.5 }, { col: -1 }, { row: -1 },
    { input_id: "" }, { shift: 1 }, { ctrl: null }, { alt: "no" }]) {
    expect(validate({ ...wheel, ...invalid })).toBeFalse();
  }
  const { cols, rows: beginRows, ...begin } = frame("terminal.begin");
  expect(validate(begin)).toBeTrue();
  expect(validate({ ...begin, cols: 1000, rows: 500 })).toBeTrue();
  for (const invalid of [{ cols }, { rows: beginRows }, { cols: 0, rows: 24 }, { cols: 80, rows: 501 }]) {
    expect(validate({ ...begin, ...invalid })).toBeFalse();
  }
  const resize = frame("terminal.resize");
  expect(resize).toBeDefined();
  expect(validate({ ...resize, cols: 1, rows: 1 })).toBeTrue();
  expect(validate({ ...resize, cols: 1000, rows: 500 })).toBeTrue();
  for (const invalid of [{ cols: 0 }, { cols: 1001 }, { cols: 80.5 }, { cols: "80" },
    { rows: 0 }, { rows: 501 }, { rows: 24.5 }, { rows: null }, { agent_key: "" }]) {
    expect(validate({ ...resize, ...invalid })).toBeFalse();
  }
  const patch = examples.find((m: { type: string }) => m.type === "world.patch");
  expect(validate({ ...patch, ops: [{ op: "put", collection: "agents", key: "k" }] })).toBe(false);
});
