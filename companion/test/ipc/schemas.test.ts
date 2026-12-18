import { expect, test } from "bun:test";
import Ajv from "ajv";

const root = `${import.meta.dir}/../../../contracts/ipc/v1`;

test("every v1 frame has a golden example and rejects invalid versions and missing fields", async () => {
  const schema = await Bun.file(`${root}/message.schema.json`).json();
  const examples = await Bun.file(`${root}/golden.json`).json();
  const validate = new Ajv().compile(schema);
  expect(examples.map((m: { type: string }) => m.type)).toEqual(
    schema.oneOf.map((s: { properties: { type: { const: string } } }) => s.properties.type.const));
  for (const [index, message] of examples.entries()) {
    expect(validate(message), message.type).toBe(true);
    expect(validate({ ...message, v: 2 })).toBe(false);
    for (const key of schema.oneOf[index].required) {
      const copy = { ...message };
      delete copy[key];
      expect(validate(copy), `${message.type}.${key}`).toBe(false);
    }
  }
  const enter = examples.find((m: { type: string }) => m.type === "terminal.key");
  expect(validate({ ...enter, key: "", text: "🌠" })).toBeTrue();
  expect(validate({ ...enter, key: "a", ctrl: true })).toBeTrue();
  for (const change of [{ key: "F1" }, { key: "a" }, { key: "" }, { text: "x" },
    { key: "", text: "\r" }, { key: "", text: "a", ctrl: true }, { key: "\u001b", alt: true }]) {
    expect(validate({ ...enter, ...change })).toBeFalse();
  }
  const patch = examples.find((m: { type: string }) => m.type === "world.patch");
  expect(validate({ ...patch, ops: [{ op: "put", collection: "agents", key: "k" }] })).toBe(false);
});
