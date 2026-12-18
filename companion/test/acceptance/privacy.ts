import { opendir } from "node:fs/promises";
import { createReadStream } from "node:fs";
import { join } from "node:path";
import assert from "node:assert/strict";
import { root } from "./desktop";
import { scenario } from "./scenarios";

export async function scan(dir: string, token: string) {
  const needles = [Buffer.from(token), Buffer.from(token, "utf16le")];
  let files = 0, hits = 0;
  for await (const entry of await opendir(dir)) {
    const path = join(dir, entry.name);
    if (entry.name.includes(token)) hits++;
    if (entry.isDirectory()) {
      const nested = await scan(path, token);
      files += nested.files;
      hits += nested.hits;
    } else if (entry.isFile()) {
      files++;
      let tail = Buffer.alloc(0);
      for await (const chunk of createReadStream(path)) {
        const bytes = Buffer.concat([tail, chunk]);
        if (needles.some(n => bytes.includes(n))) { hits++; break; }
        tail = bytes.subarray(1 - token.length * 2);
      }
    }
  }
  return { files, hits };
}

if (import.meta.main) {
  const token = crypto.randomUUID();
  await scenario("privacy", token, async dir => {
    // Desktop isolates user://, logs, config, cache, stdout/stderr and the
    // companion's TMPDIR together. Scan after both exits, before cleanup.
    const session = await scan(dir, token);
    const review = await scan(`${root}/review/out`, token);
    console.log(JSON.stringify({ session, review }));
    assert(session.files > 2 && session.hits + review.hits === 0, "private data escaped");
  });
}
