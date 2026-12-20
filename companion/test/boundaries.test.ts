import { expect, test } from "bun:test";
import { join } from "node:path";

test("only src/ovis may reference Ovis packages, including type-only imports", async () => {
  const root = join(import.meta.dir, "..");
  const files = new Bun.Glob("**/*.{ts,tsx,js,jsx,mts,cts,mjs,cjs}");
  const violations = [];
  for await (const path of files.scan(root)) {
    if (/^(src\/ovis|vendor|node_modules)\//.test(path)) continue;
    const source = await Bun.file(join(root, path)).text();
    if (/["'`](@ovis(?:-fork)?\/|[^"'`\n]*vendor\/ovis(?:-fork)?\/)/.test(source)) violations.push(path);
  }
  expect(violations).toEqual([]);
});
