import { expect, test } from "bun:test";
import Ajv from "ajv";

const root = `${import.meta.dir}/../../../contracts/ipc/v1`;

test("every v1 frame has a golden example and rejects invalid versions and missing fields", async () => {
  const schema = await Bun.file(`${root}/message.schema.json`).json();
  const examples = await Bun.file(`${root}/golden.json`).json();
  const validate = new Ajv({ strictTypes: true }).compile(schema);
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
  const frame = (type: string) => examples.find((m: { type: string }) => m.type === type);
  for (const type of ["send.confirmed", "action.result", "card.state", "voice.transcript"]) expect(frame(type)).toBeUndefined();
  const begin = frame("voice.begin");
  for (const clip_id of [-1, 1.2, 2 ** 32]) expect(validate({ ...begin, clip_id })).toBeFalse();
  expect(validate({ ...begin, input_id: "" })).toBeFalse();
  const state = frame("terminal.state");
  expect(validate({ ...state, input_id: "" })).toBeFalse();
  expect(validate({ ...state, ready: false })).toBeFalse();
  expect(validate({ ...state, ready: false, input_id: "" })).toBeTrue();
  const key = frame("terminal.key");
  expect(validate({ ...key, key: "a", ctrl: true })).toBeTrue();
  for (const invalid of [{ key: "F42" }, { key: "a" }, { key: "" }, { text: "also" }, { key: "\x1b", alt: true },
    { key: "", text: "\r" }, { key: "", text: "a", ctrl: true }, { key: "", text: "\ud800" }]) {
    expect(validate({ ...key, ...invalid })).toBeFalse();
  }
  expect(validate({ ...key, key: "", text: "雪🌠" })).toBeTrue();
  expect(validate({ ...key, key: "d", alt: true })).toBeTrue();
  const patch = examples.find((m: { type: string }) => m.type === "world.patch");
  expect(validate({ ...patch, ops: [{ op: "put", collection: "agents", key: "k" }] })).toBe(false);
});
