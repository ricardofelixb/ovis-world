import { afterEach, beforeEach, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { availableLocal, transcribeLocal } from "./index";

const originalHome = process.env.XDG_DATA_HOME;
let home: string;
let dir: string;

beforeEach(() => {
  home = mkdtempSync(join(tmpdir(), "stt test $-"));
  process.env.XDG_DATA_HOME = home;
  dir = join(home, "ovis-world/local-stt");
  mkdirSync(dir, { recursive: true });
});

afterEach(() => {
  if (originalHome === undefined) delete process.env.XDG_DATA_HOME;
  else process.env.XDG_DATA_HOME = originalHome;
  rmSync(home, { recursive: true, force: true });
});

function fakeCli(source: string) {
  writeFileSync(join(dir, "ggml-base.bin"), "fixture");
  writeFileSync(join(dir, "whisper-cli"), `#!${process.execPath}\n${source}`, { mode: 0o700 });
}

function wav(bytes = 32_000) {
  const file = Buffer.alloc(44 + bytes);
  file.write("RIFF");
  file.writeUInt32LE(file.length - 8, 4);
  file.write("WAVEfmt ", 8);
  file.writeUInt32LE(16, 16);
  file.writeUInt16LE(1, 20);
  file.writeUInt16LE(1, 22);
  file.writeUInt32LE(16_000, 24);
  file.writeUInt32LE(32_000, 28);
  file.writeUInt16LE(2, 32);
  file.writeUInt16LE(16, 34);
  file.write("data", 36);
  file.writeUInt32LE(bytes, 40);
  return file;
}

test("rejects missing, failed or empty recognition without exposing child output", async () => {
  expect(availableLocal()).toBe(false);
  await expect(transcribeLocal(wav())).rejects.toThrow(/^Local transcription unavailable$/);
  fakeCli(`
    await Bun.stdin.arrayBuffer();
    process.stderr.write('private diagnostics');
    process.stdout.write('private draft');
    process.exit(1);
  `);
  await expect(transcribeLocal(wav())).rejects.toThrow(/^Local transcription failed$/);
  fakeCli(`await Bun.stdin.arrayBuffer(); process.stdout.write('   ');`);
  await expect(transcribeLocal(wav())).rejects.toThrow(/^Local transcription failed$/);
  rmSync(join(dir, "ggml-base.bin"));
  expect(availableLocal()).toBe(false);
});

test("transcribes only the supplied WAV view over stdin with language detection", async () => {
  const input = wav();
  input[44] = 123;
  fakeCli(`
    const args = Bun.argv.slice(2);
    if (args[args.indexOf('-l') + 1] !== 'auto' || !args.includes('-')) process.exit(1);
    if (Bun.SHA256.hash(await Bun.stdin.arrayBuffer(), 'hex') !== '${Bun.SHA256.hash(input, "hex")}') process.exit(2);
    process.stdout.write('  Buenos días.\\n  Hello!  ');
  `);
  expect(availableLocal()).toBe(true);
  const padded = Buffer.concat([Buffer.of(5), input, Buffer.of(6)]);
  expect(await transcribeLocal(padded.subarray(1, -1))).toBe("Buenos días. Hello!");
});
