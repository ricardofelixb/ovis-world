import { afterEach, beforeEach, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { availableLocal, createLocalStt, localBackend, stopLocal, transcribeLocal, wakeLocal } from "./index";

const originalHome = process.env.XDG_DATA_HOME;
let home: string;
let dir: string;

beforeEach(() => {
  home = mkdtempSync(join(tmpdir(), "stt test $-"));
  process.env.XDG_DATA_HOME = home;
  dir = join(home, "ovis-world/local-stt");
  mkdirSync(dir, { recursive: true });
});

afterEach(async () => {
  await stopLocal();
  if (originalHome === undefined) delete process.env.XDG_DATA_HOME;
  else process.env.XDG_DATA_HOME = originalHome;
  rmSync(home, { recursive: true, force: true });
});

function fakeCli(source: string) {
  writeFileSync(join(dir, "ggml-base.bin"), "fixture");
  writeFileSync(join(dir, "whisper-cli"), `#!${process.execPath}\n${source}`, { mode: 0o700 });
}

function fakeServer(source: string) {
  writeFileSync(join(dir, "ggml-base.bin"), "fixture");
  writeFileSync(join(dir, "whisper-server"), `#!${process.execPath}\n${source}`, { mode: 0o700 });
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

test("only accepts complete mono 16 kHz PCM16 WAVs up to 300 seconds", async () => {
  const max = 300 * 32_000;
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

test("passes the full 300-second WAV view over stdin with language detection and thread count", async () => {
  const input = wav(300 * 32_000);
  input[44] = 123;
  input[input.length - 1] = 45;
  fakeCli(`
    const args = Bun.argv.slice(2);
    const threads = Number(args[args.indexOf('-t') + 1]);
    if (!Number.isInteger(threads) || threads < 1 || threads > 16) process.exit(3);
    if (args[args.indexOf('-l') + 1] !== 'auto' || !args.includes('-')) process.exit(1);
    if (Bun.SHA256.hash(await Bun.stdin.arrayBuffer(), 'hex') !== '${Bun.SHA256.hash(input, "hex")}') process.exit(2);
    process.stdout.write('  Buenos días.\\n  Hello!  ');
  `);
  expect(availableLocal()).toBe(true);
  const padded = Buffer.concat([Buffer.of(5), input, Buffer.of(6)]);
  expect(await transcribeLocal(padded.subarray(1, -1))).toBe("Buenos días. Hello!");
});

test("warm whisper-server binds a private 0700 Unix socket, is reused across takes, and validates WAV bytes", async () => {
  const input = wav(32_000);
  input[44] = 77;
  input[input.length - 1] = 88;
  const expectedHash = Bun.SHA256.hash(input, "hex");
  const startsFile = join(dir, "starts");
  const sockRecord = join(dir, "sockpath");
  fakeServer(`
    import { appendFileSync, statSync, writeFileSync } from "node:fs";
    import { dirname } from "node:path";
    const args = Bun.argv.slice(2);
    const get = (flag: string) => args[args.indexOf(flag) + 1] ?? "";
    const host = get("--host");
    const threads = Number(get("-t"));
    if (!host.endsWith(".sock") || args.includes("--request-path") || get("-l") !== "auto" || threads < 1 || threads > 16) process.exit(2);
    if ((statSync(dirname(host)).mode & 0o777) !== 0o700) process.exit(3);
    writeFileSync(${JSON.stringify(sockRecord)}, host);
    appendFileSync(${JSON.stringify(startsFile)}, String(process.pid) + "\\n");
    let count = 0;
    Bun.serve({
      unix: host,
      async fetch(req) {
        const url = new URL(req.url);
        if (url.pathname === "/health") return Response.json({ status: "ok" });
        if (url.pathname !== "/inference") return new Response("nope", { status: 404 });
        const form = await req.formData();
        const file = form.get("file");
        if (!(file instanceof Blob)) return new Response("missing", { status: 400 });
        const hash = Bun.SHA256.hash(await file.arrayBuffer(), "hex");
        if (hash !== ${JSON.stringify(expectedHash)}) return new Response("hash", { status: 400 });
        count++;
        if (count === 3) return Response.json({ text: "   " });
        if (count === 4) return new Response("private server error", { status: 500 });
        return Response.json({ text: "  Take " + count + "\\n ok  " });
      },
    });
  `);
  expect(availableLocal()).toBe(true);
  expect(localBackend()).toBe("server");
  wakeLocal();
  const deadline = Date.now() + 2000;
  while ((!Bun.file(startsFile).size) && Date.now() < deadline) await Bun.sleep(10);
  expect(await transcribeLocal(input)).toBe("Take 1 ok");
  expect(await transcribeLocal(input)).toBe("Take 2 ok");
  await expect(transcribeLocal(input)).rejects.toThrow(/^Local transcription failed$/);
  await expect(transcribeLocal(input)).rejects.toThrow(/^Local transcription failed$/);
  const pids = (await Bun.file(startsFile).text()).trim().split("\n");
  expect(pids).toHaveLength(1);
  const pid = Number(pids[0]);
  const sockPath = (await Bun.file(sockRecord).text()).trim();
  await stopLocal();
  expect(() => process.kill(pid, 0)).toThrow(/ESRCH/);
  expect(Bun.file(sockPath).size).toBe(0);
});

test("aborting an in-flight whisper-server request rejects with AbortError and leaves the server usable", async () => {
  const input = wav(32_000);
  fakeServer(`
    const args = Bun.argv.slice(2);
    const get = (flag: string) => args[args.indexOf(flag) + 1] ?? "";
    let calls = 0;
    Bun.serve({
      unix: get("--host"),
      async fetch(req) {
        const url = new URL(req.url);
        if (url.pathname === "/health") return Response.json({ status: "ok" });
        calls++;
        if (calls === 1) await Bun.sleep(2500);
        return Response.json({ text: "recovered" });
      },
    });
  `);
  const controller = new AbortController();
  const pending = transcribeLocal(input, controller.signal);
  await Bun.sleep(120);
  const t0 = Date.now();
  controller.abort();
  await expect(pending).rejects.toMatchObject({ name: "AbortError" });
  expect(Date.now() - t0).toBeLessThan(1000);
  expect(await transcribeLocal(input)).toBe("recovered");
});

test("falls back to whisper-cli when whisper-server fails to start", async () => {
  fakeServer(`process.exit(1);`);
  fakeCli(`await Bun.stdin.arrayBuffer(); process.stdout.write('cli fallback');`);
  expect(await transcribeLocal(wav())).toBe("cli fallback");
});

test("hung whisper-server startup bounds wait and falls back to whisper-cli within the call budget", async () => {
  const pidFile = join(dir, "hung.pid");
  fakeServer(`
    import { writeFileSync } from "node:fs";
    writeFileSync(${JSON.stringify(pidFile)}, String(process.pid));
    await Bun.sleep(30_000);
  `);
  fakeCli(`await Bun.stdin.arrayBuffer(); process.stdout.write('cli after hang');`);
  const stt = createLocalStt({ startTimeoutMs: 120, requestTimeoutMs: 2000 });
  const t0 = Date.now();
  try {
    expect(await stt.transcribeLocal(wav())).toBe("cli after hang");
    expect(Date.now() - t0).toBeLessThan(1000);
    const hungPid = Number(await Bun.file(pidFile).text());
    expect(() => process.kill(hungPid, 0)).toThrow(/ESRCH/);
  } finally {
    await stt.stopLocal();
  }
});
