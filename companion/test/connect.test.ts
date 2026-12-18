import { expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { configuredHost } from "../src/ovis/connect";

test("only local config chooses the host and credential kind", async () => {
  const dir = await mkdtemp(join(tmpdir(), "world-"));
  const file = join(dir, "ovis-world/config.json");
  const url = "http://127.0.0.1:12345";
  const env = { XDG_CONFIG_HOME: dir, OVIS_URL: url, OVIS_TOKEN: crypto.randomUUID(), OVIS_DEVICE_TOKEN: crypto.randomUUID() };
  try {
    await expect(configuredHost(env)).rejects.toThrow("Ovis URL not configured");
    await Bun.write(file, JSON.stringify({ url }));
    expect(await configuredHost(env)).toEqual({ url });
    await Bun.write(file, JSON.stringify({ url, token_env: "OVIS_DEVICE_TOKEN" }));
    expect(await configuredHost(env)).toEqual({ url, deviceToken: env.OVIS_DEVICE_TOKEN });
    await Bun.write(file, JSON.stringify({ url, token_env: "OTHER" }));
    await expect(configuredHost(env)).rejects.toThrow("token_env");
  } finally {
    await rm(dir, { recursive: true });
  }
});
