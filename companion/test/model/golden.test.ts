import { expect, test } from "bun:test";
import { readdir } from "node:fs/promises";
import { replay } from "./replay";

const root = new URL("../../../contracts/scenarios/", import.meta.url);
for (const file of await readdir(root)) {
  if (!file.endsWith(".yaml")) continue;
  const name = file.slice(0, -5);
  test(`${name}: two replays match the committed world`, async () => {
    const expected = await Bun.file(new URL(`golden/${name}.json`, root)).text();
    for (let run = 0; run < 2; run++) {
      const models = await replay(name);
      expect(JSON.stringify(models.at(-1), null, 2) + "\n").toBe(expected);
    }
  });
}

test("night shift updates only the second desk, leaving solar done-unseen", async () => {
  const models = await replay("night-shift");
  expect(models.map(m => Object.values(m.agents).map(a => a.attention))).toEqual([
    ["blocked", "working", "done"], ["blocked", "done", "done"], ["blocked", "working", "done"],
  ]);
});

test("prompt replay retains only the presence of the question", async () => {
  const models = await replay("prompt-card");
  expect(models.map(m => m.agents["conv:local:orbit"]!.pendingPrompt)).toEqual([false, true, false]);
  expect(JSON.stringify(models)).not.toContain("constellation");
});
