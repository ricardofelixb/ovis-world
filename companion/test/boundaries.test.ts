import { expect, test } from "bun:test";
import { join } from "node:path";

test("companion course and fixtures cannot import the retired backend", async () => {
  const root = join(import.meta.dir, "..");
  const files = new Bun.Glob("**/*.{ts,tsx,js,jsx,mts,cts,mjs,cjs}");
  const violations = [];
  for await (const path of files.scan(root)) {
    if (/^(vendor|node_modules)\//.test(path)) continue;
    const source = await Bun.file(join(root, path)).text();
    if (/["'`](@ovis\/|[^"'`\n]*(vendor\/ovis|src\/ovis|\.\.\/ovis|fake-ovis)\/)/.test(source)) violations.push(path);
  }
  expect(violations).toEqual([]);
});
