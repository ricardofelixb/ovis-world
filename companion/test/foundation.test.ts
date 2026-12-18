import { expect, test } from "bun:test";
import config from "../tsconfig.json";

test("the companion requires strict TypeScript", () => {
  expect(config.compilerOptions.strict).toBe(true);
});
