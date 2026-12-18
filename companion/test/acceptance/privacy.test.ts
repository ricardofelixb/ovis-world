import { test, expect } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { scan } from "./privacy";

test("privacy audit finds canaries inside nested binary logs without disclosing them", async () => {
  const dir = await mkdtemp(`${tmpdir()}/audit-`);
  try {
    const token = crypto.randomUUID();
    await Bun.write(`${dir}/clean`, token.slice(0, -1));
    expect(await scan(dir, token)).toEqual({ files: 1, hits: 0 });
    await Bun.write(`${dir}/user/logs/.backup`, Buffer.concat([Buffer.alloc(65535), Buffer.from(token)]));
    await Bun.write(`${dir}/cache`, Buffer.from(token, "utf16le"));
    expect(await scan(dir, token)).toEqual({ files: 3, hits: 2 });
  } finally {
    await rm(dir, { recursive: true });
  }
});
