import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { startFakeOvis } from "./index";

test("the read-only probe sends no frames and prints no host or session fields", async () => {
  const host = await startFakeOvis("night-shift");
  const dir = await mkdtemp(join(tmpdir(), "probe-"));
  try {
    await Bun.write(join(dir, "ovis-world/config.json"), JSON.stringify({ url: host.url }));
    const probe = Bun.spawn([join(import.meta.dir, "../../../tools/ovis-probe.sh"), "--read-only"], {
      env: { ...process.env, XDG_CONFIG_HOME: dir }, stdout: "pipe", stderr: "pipe",
    });
    expect(await probe.exited).toBe(0);
    const result = await new Response(probe.stdout).json();
    expect(result).toEqual({ version: "1.0.0", features: expect.arrayContaining(["session-target"]), roster_count: 3 });
    expect(host.log.frames).toBeEmpty();
    expect(host.log.requests.sort()).toEqual(["GET /api/health", "GET /api/session/passive?targets=1", "GET /ws"]);
  } finally {
    await host.close();
    await rm(dir, { recursive: true });
  }
});
