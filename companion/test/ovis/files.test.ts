import { expect, test } from "bun:test";
import { emptyWorld, type AgentRecord, type MachineRecord } from "../../src/model";
import { MAX_FILE_BYTES } from "../../src/ipc/files";
import { fileReader } from "../../src/ovis/files";
import { startFakeOvis } from "../fake-ovis";

const agent = (paneId: string, machineId: string, freshness = "live") => ({ key: paneId, paneId, machineId, freshness }) as AgentRecord;
const pc = (state: string) => ({ state, freshness: "live" }) as MachineRecord;
const info = { path: "/home/fern/a.png", name: "a.png", size: 5, modified: "2026-01-01T00:00:00Z", mime: "image/png", kind: "image" };
const bytes = new TextEncoder().encode("hello");
const denied = (code: string, status: number) => Response.json({ error: { code, message: "/private/place" } }, { status });

type Host = { stat: () => Response | Promise<Response>; file: (request: Request) => Response | Promise<Response> };

async function desk(host: Partial<Host>, run: (desk: {
  ask(message: object): void; frames: Record<string, unknown>[]; packets: Buffer[]; asked(): string[];
  until(done: () => boolean): Promise<void>; owner: AbortController; pressure: { blocked: boolean };
}) => Promise<void>, timeout?: number) {
  const { stat, file }: Host = { stat: () => Response.json(info), file: () => new Response(bytes), ...host };
  const fake = await startFakeOvis({ runtime: "hc", steps: [] }, { file: (_machine, route, request) => route === "stat" ? stat() : file(request) });
  const owner = new AbortController();
  const frames: Record<string, unknown>[] = [];
  const packets: Buffer[] = [];
  const pressure = { blocked: false };
  const world = { ...emptyWorld(), needsSnapshot: false, machines: { local: pc("connected"), sky: pc("connected"), west: pc("offline") },
    agents: { a: agent("p1", "local"), far: agent("p2", "sky"), gone: agent("p3", "local", "away"), off: agent("p4", "west") } };
  const request = fileReader({ url: fake.url }, frame => frames.push(frame), owner.signal, () => world,
    packet => { packets.push(packet); frames.push({ type: "file.chunk" }); }, () => pressure.blocked, timeout);
  try {
    await run({
      ask: message => request(message as Parameters<typeof request>[0]), frames, packets, owner, pressure,
      asked: () => fake.log.requests.filter(r => r.includes("/fs/")),
      async until(done) {
        for (let i = 0; i < 400 && !done(); i++) await Bun.sleep(5);
        expect(done()).toBeTrue();
      },
    });
  } finally {
    owner.abort();
    await fake.close();
  }
}

const open = (stream_id: number, path = "~/a.png", agent_key = "a") => ({ v: 1, type: "file.open", stream_id, agent_key, path });

test("an agent on another PC has its file described, then read, on that PC and in its pane", async () => {
  await desk({}, async ({ ask, frames, packets, asked, until }) => {
    ask(open(7, "~/a.png", "far"));
    await until(() => frames.length === 1);
    expect(frames).toEqual([{ type: "file.info", stream_id: 7, path: "/home/fern/a.png", name: "a.png", size: 5, kind: "image", mime: "image/png" }]);
    // Describing a file never reads it.
    expect(asked()).toEqual(["GET /api/machines/sky/fs/stat?path=%7E%2Fa.png&pane_id=p2"]);
    ask({ v: 1, type: "file.read", stream_id: 7 });
    ask({ v: 1, type: "file.read", stream_id: 7 });
    await until(() => frames.length === 3);
    // The pane's folder may have changed, so the read names what the host found.
    expect(asked().slice(1)).toEqual(["GET /api/machines/sky/fs/file?path=%2Fhome%2Ffern%2Fa.png&pane_id=p2"]);
    expect(frames.slice(1)).toEqual([{ type: "file.chunk" }, { type: "file.end", stream_id: 7 }]);
    expect(packets[0]!.toString("hex")).toBe(`01000000070000000000000005000000${Buffer.from("hello").toString("hex")}`);
  });
});

test("a request that names no live agent or no whole path never reaches a host", async () => {
  await desk({}, async ({ ask, frames, asked }) => {
    const refused = [open(1, "../a.png"), open(2, "/"), open(3, "//nas/a.png"), open(4, "/a\n.png"), open(5, `/${"a".repeat(2048)}`),
      open(6, "/a.png", "nobody"), open(7, "/a.png", "gone"), open(8, "/a.png", "off")];
    for (const message of refused) ask(message);
    ask({ ...open(9), machine_id: "sky" });
    ask({ v: 1, type: "file.read", stream_id: 1 });
    await Bun.sleep(30);
    expect(frames).toEqual(refused.map(({ stream_id }, i) => ({ type: "file.end", stream_id, error: i < 5 ? "failed" : "offline" })));
    expect(asked()).toEqual([]);
  });
});

test("the file is named with the folder the host found, spaces and all", async () => {
  const stat = () => Response.json({ ...info, path: "/srv/web  site/\u202Ea.png" });
  await desk({ stat }, async ({ ask, frames, asked, until }) => {
    ask(open(1));
    await until(() => frames.length === 1);
    expect(frames[0]).toMatchObject({ type: "file.info", path: "/srv/web  site/a.png" });
    ask({ v: 1, type: "file.read", stream_id: 1 });
    await until(() => frames.length === 3);
    expect(new URL(asked()[1]!.split(" ")[1]!, "http://host").searchParams.get("path")).toBe("/srv/web  site/\u202Ea.png");
  });
});

test("a name several files have lists them, and none is read", async () => {
  const candidates = ["/srv/app/main.ts", "/srv/web  site/main.ts", "relative/main.ts", ...Array.from({ length: 10 }, (_, i) => `/srv/${i}/main.ts`)];
  const stat = () => Response.json({ error: { code: "ambiguous_path", message: "/private/place", candidates } }, { status: 409 });
  await desk({ stat }, async ({ ask, frames, asked, until }) => {
    ask(open(1, "main.ts"));
    await until(() => frames.length === 1);
    ask({ v: 1, type: "file.read", stream_id: 1 });
    await Bun.sleep(30);
    expect(frames).toEqual([{ type: "file.end", stream_id: 1, error: "ambiguous",
      candidates: candidates.filter(path => path.startsWith("/")).slice(0, 10) }]);
    expect(asked()).toEqual(["GET /api/fs/stat?path=main.ts&pane_id=p1"]);
  });
});

test("a refusal gives a plain reason and none of the host's words", async () => {
  for (const [response, error] of [
    [() => denied("not_found", 404), "not_found"], [() => denied("outside_root", 403), "denied"], [() => denied("read_only", 403), "denied"],
    [() => denied("machine_offline", 503), "offline"], [() => denied("too_large", 413), "too_large"], [() => denied("odd", 500), "failed"],
    [() => Response.json({ ...info, size: "5" }), "failed"], [() => new Response("<html>"), "failed"],
    [() => Response.json({ ...info, path: "a.png" }), "failed"], [() => denied("ambiguous_path", 409), "failed"],
  ] as const) {
    await desk({ stat: response }, async ({ ask, frames, until }) => {
      ask(open(1));
      await until(() => frames.length === 1);
      expect(frames).toEqual([{ type: "file.end", stream_id: 1, error }]);
    });
  }
});

test("the size limit holds before the read and during it", async () => {
  await desk({ stat: () => Response.json({ ...info, size: MAX_FILE_BYTES + 1 }) }, async ({ ask, frames, asked, until }) => {
    ask(open(1));
    await until(() => frames.length === 1);
    ask({ v: 1, type: "file.read", stream_id: 1 });
    await until(() => frames.length === 2);
    expect(frames).toEqual([expect.objectContaining({ type: "file.info", size: MAX_FILE_BYTES + 1 }), { type: "file.end", stream_id: 1, error: "too_large" }]);
    expect(asked()).toHaveLength(1);
  });
  // The file grew after it was described.
  await desk({ file: () => new Response(new Uint8Array(MAX_FILE_BYTES + 1)) }, async ({ ask, frames, packets, until }) => {
    ask(open(1));
    await until(() => frames.length === 1);
    ask({ v: 1, type: "file.read", stream_id: 1 });
    await until(() => frames.length === 2);
    expect(frames[1]).toEqual({ type: "file.end", stream_id: 1, error: "too_large" });
    expect(packets).toBeEmpty();
  });
});

test("closing or opening another file cancels the read and silences it", async () => {
  let cancelled = 0;
  const slow = (request: Request) => new Promise<Response>(() => { request.signal.onabort = () => cancelled++; });
  await desk({ file: slow }, async ({ ask, frames, asked, until, owner }) => {
    for (const [id, end] of [[1, () => ask({ v: 1, type: "file.close", stream_id: 1 })], [2, () => ask(open(3))]] as const) {
      ask(open(id));
      await until(() => frames.some(f => f.type === "file.info" && f.stream_id === id));
      ask({ v: 1, type: "file.close", stream_id: 99 });
      ask({ v: 1, type: "file.read", stream_id: id });
      await until(() => asked().filter(r => r.includes("/fs/file")).length === id);
      end();
      await until(() => cancelled === id);
    }
    await until(() => frames.some(f => f.stream_id === 3));
    owner.abort();
    ask(open(4));
    await Bun.sleep(20);
    expect(frames.map(f => [f.type, f.stream_id])).toEqual([["file.info", 1], ["file.info", 2], ["file.info", 3]]);
  });
});

test("a silent host times out, and bytes wait while the link is busy", async () => {
  await desk({ stat: () => new Promise<Response>(() => {}) }, async ({ ask, frames, until }) => {
    ask(open(1));
    await until(() => frames.length === 1);
    expect(frames).toEqual([{ type: "file.end", stream_id: 1, error: "timeout" }]);
  }, 40);
  await desk({}, async ({ ask, frames, packets, pressure, until }) => {
    ask(open(1));
    await until(() => frames.length === 1);
    pressure.blocked = true;
    ask({ v: 1, type: "file.read", stream_id: 1 });
    await Bun.sleep(60);
    expect(packets).toBeEmpty();
    pressure.blocked = false;
    await until(() => frames.length === 3);
  });
});
