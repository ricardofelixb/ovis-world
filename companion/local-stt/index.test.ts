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

test("disconnect kills a running decoder and prevents another launch", async () => {
  const controller = new AbortController();
  const pid = join(dir, "pid");
  fakeCli(`
    await Bun.write(import.meta.dir + '/pid', String(process.pid));
    await Bun.sleep(2500);
  `);
  const pending = transcribeLocal(wav(60 * 32_000), controller.signal);
  const deadline = Date.now() + 1500;
  while (!Bun.file(pid).size && Date.now() < deadline) await Bun.sleep(5);
  const started = Date.now();
  controller.abort();
  await expect(pending).rejects.toMatchObject({ name: "AbortError" });
  expect(Date.now() - started).toBeLessThan(1000);
  const child = Number(await Bun.file(pid).text());
  expect(child).toBeGreaterThan(0);
  expect(() => process.kill(child, 0)).toThrow(/ESRCH/);
  rmSync(join(dir, "whisper-cli"));
  await expect(transcribeLocal(wav(), controller.signal)).rejects.toMatchObject({ name: "AbortError" });
});

test("only accepts complete mono 16 kHz PCM16 WAVs up to 60 seconds", async () => {
  const max = 60 * 32_000;
  const malformed = [Buffer.alloc(0), wav(0), wav(1), wav(max + 2), wav().subarray(0, -2)];
  for (const offset of [0, 4, 8, 12, 16, 20, 22, 24, 28, 32, 34, 36, 40]) {
    const bad = wav();
    bad[offset] ^= 1;
    malformed.push(bad);
  }
  for (const bad of malformed) {
    await expect(transcribeLocal(bad)).rejects.toThrow(/^Invalid local WAV$/);
  }

  fakeCli(`await Bun.stdin.arrayBuffer(); process.stdout.write('ok');`);
  expect(await transcribeLocal(wav(2))).toBe("ok");
  expect(await transcribeLocal(wav(max))).toBe("ok");
  // Encoders can add padded metadata between fmt and data.
  const input = wav();
  const extra = Buffer.from("JUNK\x01\0\0\0x\0");
  const tagged = Buffer.concat([input.subarray(0, 36), extra, input.subarray(36)]);
  tagged.writeUInt32LE(tagged.length - 8, 4);
  expect(await transcribeLocal(tagged)).toBe("ok");
  tagged.writeUInt32LE(0xffffffff, 40);
  await expect(transcribeLocal(tagged)).rejects.toThrow(/^Invalid local WAV$/);
});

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

test("passes the full 60-second WAV view over stdin with language detection", async () => {
  const input = wav(60 * 32_000);
  input[44] = 123;
  input[input.length - 1] = 45;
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
