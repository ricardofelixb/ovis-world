import assert from "node:assert/strict";
import { fakeDesk } from "../fake-hc/desk";
import { installFakeStt } from "../voice/hc-fixture";
import { desktop } from "./desktop";

export async function scenario(mode: string, text = "Survey ready", audit?: (dir: string) => Promise<void>) {
  const fake = await fakeDesk();
  try {
    await desktop(mode, fake.path, 100000, line => {
      if (line === "STEP reply") fake.status("p1", "working");
    }, [], { QA_WAV: `${import.meta.dir}/../voice/ready.wav`, QA_TEXT: text }, audit,
    dir => installFakeStt(dir, text));
    const writes = fake.writes.join("");
    assert(fake.calls.some(c => c.method === "terminal.attach" && (c.params as { observe: boolean }).observe === true));
    if (mode === "observer") assert.equal(writes, "");
    else {
      assert.equal(writes.split(text).length, 2, "one local transcript insertion");
      assert.equal(fake.writes.filter(w => w === "\r").length, 1, "one explicit submit");
    }
  } finally { await fake.close(); }
}

if (import.meta.main) {
  for (const mode of Bun.argv.length > 2 ? Bun.argv.slice(2) : ["observer", "night-shift", "interrupt"]) {
    await scenario(mode);
    console.log(`Acceptance: ${mode}`);
  }
}
