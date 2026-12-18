import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { emptyWorld, reduce } from "../../src/model";
import { discover } from "../../src/ovis/discovery";
import { startFakeOvis } from "../fake-ovis";

test("configured SDK discovery observes the roster and rebuilds after an event socket drop", async () => {
  const host = await startFakeOvis("reconnect", { requireToken: true });
  const root = await mkdtemp(join(tmpdir(), "world-test-"));
  const owner = new AbortController();
  try {
    await Bun.write(join(root, "ovis-world/config.json"), JSON.stringify({ url: host.url, token_env: "OVIS_TOKEN" }));
    let world = emptyWorld();
    const watching = discover(owner.signal, event => { world = reduce(world, event).model; }, () => {},
      { XDG_CONFIG_HOME: root, OVIS_TOKEN: host.token });
    const agent = () => world.agents["conv:local:orbit"];
    async function waitFor(value: "working" | "stale" | "done") {
      const field = value === "stale" ? "freshness" : "attention";
      for (let i = 0; i < 200 && agent()?.[field] !== value; i++) await Bun.sleep(10);
      expect(agent()?.[field]).toBe(value);
    }
    await waitFor("working");
    host.advance(150);
    await waitFor("stale");
    await waitFor("done");
    owner.abort();
    await watching;
    expect(host.log.requests).toContain("GET /api/machines");
    expect(host.log.requests.every(path => path.startsWith("GET "))).toBe(true);
    expect(host.log.frames.map(f => f.type === "role" && f.mode)).toEqual(["observe", "observe"]);
  } finally {
    owner.abort();
    await host.close();
    await rm(root, { recursive: true });
  }
});
