import { randomBytes } from "node:crypto";
import { accessSync, chmodSync, constants, mkdtempSync, rmSync, statSync, writeFileSync } from "node:fs";
import { readdir, readFile, rm } from "node:fs/promises";
import { request } from "node:http";
import { availableParallelism, homedir, tmpdir } from "node:os";
import { isAbsolute, join } from "node:path";

interface Installation {
  dir: string;
  model: string;
  server: string | null;
  cli: string | null;
  stamp: string;
}

interface RunningServer {
  socketPath: string;
  socketDir: string;
  stamp: string;
  child: Bun.Subprocess;
  exited: Promise<number>;
  dead: boolean;
  kill: () => void;
}

export interface LocalSttOptions {
  startTimeoutMs?: number;
  requestTimeoutMs?: number;
  idleMs?: number;
}

const MAX_PCM = 300 * 16_000 * 2;
const DEFAULT_REQUEST_TIMEOUT_MS = 180_000;
const DEFAULT_START_TIMEOUT_MS = 5_000;
const DEFAULT_IDLE_MS = 10 * 60_000;
const MAX_RESPONSE_BYTES = 1024 * 1024;

function dataDir(): string {
  const xdg = process.env.XDG_DATA_HOME;
  const root = xdg && isAbsolute(xdg) ? xdg : join(homedir(), ".local/share");
  return join(root, "ovis-world/local-stt");
}

function executableFile(path: string): { size: number; mtimeMs: number } | null {
  try {
    accessSync(path, constants.X_OK);
    const info = statSync(path);
    return info.isFile() ? { size: info.size, mtimeMs: info.mtimeMs } : null;
  } catch {
    return null;
  }
}

function installation(): Installation | null {
  const dir = dataDir();
  const model = join(dir, "ggml-base.bin");
  try {
    accessSync(model, constants.R_OK);
    const weights = statSync(model);
    if (!weights.isFile() || weights.size <= 0) return null;
    const serverPath = join(dir, "whisper-server");
    const cliPath = join(dir, "whisper-cli");
    const serverInfo = executableFile(serverPath);
    const cliInfo = executableFile(cliPath);
    if (!serverInfo && !cliInfo) return null;
    const stamp = [
      dir,
      model, weights.size, weights.mtimeMs,
      serverInfo ? `${serverPath}:${serverInfo.size}:${serverInfo.mtimeMs}` : "",
    ].join("|");
    return { dir, model, server: serverInfo ? serverPath : null, cli: cliInfo ? cliPath : null, stamp };
  } catch {
    // Missing or inaccessible local files mean the option isn't installed.
  }
  return null;
}

function localThreads(): number {
  return Math.max(1, Math.min(16, availableParallelism()));
}

function tiedToParent(command: string[]): string[] {
  const setpriv = process.platform === "linux" && Bun.which("setpriv");
  return setpriv ? [setpriv, "--pdeathsig", "KILL", "--", ...command] : command;
}

function isMonoPCM(fmt: Buffer): boolean {
  return fmt.length === 16 && fmt.readUInt16LE(0) === 1 && fmt.readUInt16LE(2) === 1 &&
    fmt.readUInt32LE(4) === 16_000 && fmt.readUInt32LE(8) === 32_000 &&
    fmt.readUInt16LE(12) === 2 && fmt.readUInt16LE(14) === 16;
}

function audioChunks(file: Buffer) {
  const invalid = new Error("Invalid local WAV");
  let format: Buffer | undefined;
  let data: Buffer | undefined;
  for (let pos = 12; pos < file.length;) {
    if (pos + 8 > file.length) throw invalid;
    const id = file.toString("latin1", pos, pos + 4);
    const size = file.readUInt32LE(pos + 4);
    const end = pos + 8 + size;
    const next = end + (size & 1);
    if (next > file.length) throw invalid;
    if (id === "fmt ") {
      if (format || !isMonoPCM(file.subarray(pos + 8, end))) throw invalid;
      format = file.subarray(pos, end);
    } else if (id === "data") {
      if (!format || data || !size || size % 2 || size > MAX_PCM) throw invalid;
      data = file.subarray(pos, end);
    }
    pos = next;
  }
  if (!format || !data) throw invalid;
  return { format, data };
}

function checkedWav(input: Uint8Array): Buffer {
  if (input.byteLength < 46 || input.byteLength > MAX_PCM + 4096) throw new Error("Invalid local WAV");
  // Snapshot before validation so the caller can reuse its capture buffer.
  const file = Buffer.from(input);
  if (file.toString("latin1", 0, 4) !== "RIFF" || file.readUInt32LE(4) !== file.length - 8 ||
      file.toString("latin1", 8, 12) !== "WAVE") throw new Error("Invalid local WAV");

  // Forward only format and audio, never encoder metadata.
  const { format, data } = audioChunks(file);
  if (file.length === 12 + format.length + data.length) return file;
  const clean = Buffer.concat([file.subarray(0, 12), format, data]);
  clean.writeUInt32LE(clean.length - 8, 4);
  return clean;
}

function healthOk(socketPath: string): Promise<boolean> {
  return new Promise(resolve => {
    const req = request({ socketPath, path: "/health", method: "GET", timeout: 500 }, res => {
      res.resume();
      resolve(res.statusCode === 200);
    });
    req.on("error", () => resolve(false));
    req.on("timeout", () => { req.destroy(); resolve(false); });
    req.end();
  });
}

function alive(pid: number): boolean {
  try {
    return pid > 0 && process.kill(pid, 0);
  } catch (error) {
    return (error as NodeJS.ErrnoException).code === "EPERM";
  }
}

function postInference(socketPath: string, wav: Buffer, timeoutMs: number, signal?: AbortSignal): Promise<{ status: number; body: string }> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) {
      reject(new DOMException("Transcription cancelled", "AbortError"));
      return;
    }
    const boundary = `----ovis${randomBytes(12).toString("hex")}`;
    const head = Buffer.from(
      `--${boundary}\r\nContent-Disposition: form-data; name="response_format"\r\n\r\njson\r\n` +
      `--${boundary}\r\nContent-Disposition: form-data; name="temperature"\r\n\r\n0.0\r\n` +
      `--${boundary}\r\nContent-Disposition: form-data; name="language"\r\n\r\nauto\r\n` +
      `--${boundary}\r\nContent-Disposition: form-data; name="no_timestamps"\r\n\r\ntrue\r\n` +
      `--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="take.wav"\r\nContent-Type: audio/wav\r\n\r\n`,
    );
    const tail = Buffer.from(`\r\n--${boundary}--\r\n`);
    const payload = Buffer.concat([head, wav, tail]);
    let settled = false;
    const finish = (fn: () => void) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      signal?.removeEventListener("abort", onAbort);
      fn();
    };
    const req = request({
      socketPath,
      path: "/inference",
      method: "POST",
      headers: {
        "content-type": `multipart/form-data; boundary=${boundary}`,
        "content-length": String(payload.length),
      },
    }, res => {
      const chunks: Buffer[] = [];
      let total = 0;
      res.on("data", chunk => {
        total += chunk.length;
        if (total > MAX_RESPONSE_BYTES) {
          req.destroy();
          finish(() => reject(new Error("Local transcription failed")));
          return;
        }
        chunks.push(chunk);
      });
      res.on("end", () => finish(() => resolve({ status: res.statusCode ?? 0, body: Buffer.concat(chunks).toString("utf8") })));
      res.on("error", err => finish(() => reject(err)));
    });
    const onAbort = () => finish(() => {
      req.destroy();
      reject(new DOMException("Transcription cancelled", "AbortError"));
    });
    const timer = setTimeout(() => finish(() => {
      req.destroy();
      reject(new Error("Local transcription timeout"));
    }), Math.max(1, timeoutMs));
    signal?.addEventListener("abort", onAbort, { once: true });
    req.on("error", err => finish(() => reject(err)));
    req.end(payload);
  });
}

async function transcribeViaCli(cli: string, model: string, input: Buffer, timeoutMs: number, signal?: AbortSignal): Promise<string> {
  try {
    // v1.8.4+ otherwise inherits '-' as the output basename and disables live stdout.
    // No file format is enabled, so only the normal stdout callback writes text.
    const args = [cli, "-t", String(localThreads()), "-m", model, "-l", "auto", "-nt", "-np", "-of", "/dev/null", "-f", "-"];
    const child = Bun.spawn(args, {
      stdin: input,
      stdout: "pipe",
      stderr: "ignore",
      signal,
      timeout: Math.max(1, timeoutMs),
      killSignal: "SIGKILL",
    });
    const [code, output] = await Promise.all([child.exited, new Response(child.stdout).text()]);
    if (!signal?.aborted && code === 0 && output.trim()) return output.trim().replace(/\s+/g, " ");
  } catch {
    // Never forward process diagnostics or partial transcripts.
  }
  if (signal?.aborted) throw new DOMException("Transcription cancelled", "AbortError");
  throw new Error("Local transcription failed");
}

function untilSignal<T>(work: Promise<T>, signal?: AbortSignal): Promise<T> {
  if (!signal) return work;
  if (signal.aborted) return Promise.reject(new DOMException("Transcription cancelled", "AbortError"));
  return new Promise((resolve, reject) => {
    const onAbort = () => reject(new DOMException("Transcription cancelled", "AbortError"));
    signal.addEventListener("abort", onAbort, { once: true });
    work.then(
      value => { signal.removeEventListener("abort", onAbort); resolve(value); },
      error => { signal.removeEventListener("abort", onAbort); reject(error); },
    );
  });
}

export function createLocalStt(options: LocalSttOptions = {}) {
  const startTimeoutMs = options.startTimeoutMs ?? DEFAULT_START_TIMEOUT_MS;
  const requestTimeoutMs = options.requestTimeoutMs ?? DEFAULT_REQUEST_TIMEOUT_MS;
  const idleMs = options.idleMs ?? DEFAULT_IDLE_MS;

  let activeServer: RunningServer | undefined;
  let starting: { stamp: string; controller: AbortController; promise: Promise<RunningServer> } | undefined;
  let activeRequests = 0;
  let idleTimer: ReturnType<typeof setTimeout> | undefined;

  function scheduleIdle() {
    clearTimeout(idleTimer);
    if (!activeRequests && activeServer) {
      idleTimer = setTimeout(() => { void stopLocal(); }, idleMs);
      idleTimer.unref();
    }
  }

  async function launchServer(files: Installation & { server: string }, cancel: AbortSignal, timeoutMs: number): Promise<RunningServer> {
    if (cancel.aborted) throw new Error("Server start cancelled");
    // Private 0700 directory isolates the Unix socket from other local UIDs and stays well under sun_path's 108-byte limit.
    const socketDir = mkdtempSync(join(tmpdir(), "ow-stt-"));
    chmodSync(socketDir, 0o700);
    const socketPath = join(socketDir, "s.sock");
    const args = tiedToParent([
      files.server,
      "--host", socketPath,
      "--port", "1",
      "--public", join(socketDir, ".empty"),
      "-m", files.model,
      "-t", String(localThreads()),
      "-l", "auto",
      "-nt",
    ]);
    let child: Bun.Subprocess;
    try {
      child = Bun.spawn(args, {
        stdin: "ignore",
        stdout: "ignore",
        stderr: "ignore",
        windowsHide: true,
      });
    } catch (error) {
      rmSync(socketDir, { recursive: true, force: true });
      throw error;
    }
    child.unref();
    const record = join(files.dir, `server-${child.pid}`);
    let dead = false;
    const kill = () => {
      dead = true;
      try { child.kill("SIGKILL"); } catch { /* already gone */ }
      rmSync(record, { force: true });
      rmSync(socketDir, { recursive: true, force: true });
    };
    process.once("exit", kill);
    const exited = child.exited.then(code => {
      dead = true;
      process.off("exit", kill);
      rmSync(record, { force: true });
      rmSync(socketDir, { recursive: true, force: true });
      if (activeServer?.child === child) activeServer = undefined;
      return code;
    });
    const onCancel = () => kill();
    cancel.addEventListener("abort", onCancel, { once: true });
    try {
      writeFileSync(record, `${process.pid}\n${socketDir}\n`, { mode: 0o600 });
      const deadline = Date.now() + Math.max(1, timeoutMs);
      while (!dead && !cancel.aborted && Date.now() < deadline) {
        if (await healthOk(socketPath)) {
          if (cancel.aborted) throw new Error("Server start cancelled");
          const running: RunningServer = {
            socketPath, socketDir, stamp: files.stamp, child, exited,
            get dead() { return dead; },
            kill,
          };
          activeServer = running;
          return running;
        }
        await Bun.sleep(15);
      }
      throw new Error("Server failed to start");
    } catch (error) {
      kill();
      await exited;
      throw error;
    } finally {
      cancel.removeEventListener("abort", onCancel);
    }
  }

  async function ensureServer(files: Installation & { server: string }, waitMs: number): Promise<RunningServer> {
    if (activeServer && !activeServer.dead && activeServer.stamp === files.stamp) return activeServer;
    if (activeServer && (activeServer.dead || activeServer.stamp !== files.stamp)) await stopLocal();
    if (starting && starting.stamp === files.stamp) return starting.promise;
    if (starting && starting.stamp !== files.stamp) await stopLocal();
    const controller = new AbortController();
    const promise = launchServer(files, controller.signal, waitMs);
    const entry = { stamp: files.stamp, controller, promise };
    starting = entry;
    const clear = () => { if (starting === entry) starting = undefined; };
    promise.then(clear, clear);
    return promise;
  }

  function wakeLocal(): void {
    const files = installation();
    if (!files?.server) return;
    void ensureServer(files as Installation & { server: string }, startTimeoutMs).then(() => scheduleIdle(), () => {});
  }

  async function stopLocal(): Promise<void> {
    clearTimeout(idleTimer);
    idleTimer = undefined;
    const pending = starting;
    starting = undefined;
    pending?.controller.abort();
    const own = activeServer;
    activeServer = undefined;
    if (own) {
      own.kill();
      await own.exited;
    }
    if (pending) {
      const started = await pending.promise.catch(() => undefined);
      if (started && started !== own) {
        started.kill();
        await started.exited;
      }
    }
  }

  async function stopLeftoversLocal(): Promise<void> {
    const dir = dataDir();
    for (const name of await readdir(dir).catch(() => [])) {
      const pid = Number(/^server-(\d+)$/.exec(name)?.[1]);
      const record = join(dir, name);
      if (!pid) continue;
      const lines = (await readFile(record, "utf8").catch(() => "")).split(/\r?\n/);
      if (alive(Number(lines[0]))) continue;
      try {
        const cmd = await Bun.spawn(["ps", "-ww", "-o", "command=", "-p", String(pid)], {
          stdin: "ignore", stdout: "pipe", stderr: "ignore",
        }).stdout.text();
        if (cmd.includes(dir) && /whisper-server/.test(cmd)) {
          try { process.kill(pid, "SIGKILL"); } catch { /* already exited */ }
        }
      } catch { /* ignore */ }
      const sockDir = lines[1]?.trim();
      if (sockDir && sockDir.startsWith(join(tmpdir(), "ow-stt-"))) {
        await rm(sockDir, { recursive: true, force: true }).catch(() => {});
      }
      await rm(record, { force: true });
    }
  }

  async function transcribeLocal(wav: Uint8Array, signal?: AbortSignal): Promise<string> {
    if (signal?.aborted) throw new DOMException("Transcription cancelled", "AbortError");
    const input = checkedWav(wav);
    const files = installation();
    if (!files) throw new Error("Local transcription unavailable");
    const callDeadline = Date.now() + requestTimeoutMs;
    if (files.server) {
      activeRequests++;
      clearTimeout(idleTimer);
      let serverResponded = false;
      let server: RunningServer | undefined;
      try {
        const startBudget = Math.min(startTimeoutMs, Math.max(1, callDeadline - Date.now()));
        const startLimit = AbortSignal.timeout(startBudget);
        const startSignal = signal ? AbortSignal.any([signal, startLimit]) : startLimit;
        server = await untilSignal(ensureServer(files as Installation & { server: string }, startBudget), startSignal);
        const remaining = callDeadline - Date.now();
        if (remaining <= 0) throw new Error("Local transcription timeout");
        const { status, body } = await postInference(server.socketPath, input, remaining, signal);
        serverResponded = true;
        if (status === 200) {
          const parsed = JSON.parse(body) as { text?: unknown };
          const text = typeof parsed.text === "string" ? parsed.text.trim().replace(/\s+/g, " ") : "";
          if (text) return text;
        }
        throw new Error("Local transcription failed");
      } catch (error) {
        if (signal?.aborted) {
          throw new DOMException("Transcription cancelled", "AbortError");
        }
        if (!serverResponded) {
          if (!server || activeServer === server) await stopLocal();
          const remaining = callDeadline - Date.now();
          if (files.cli && remaining > 0) return transcribeViaCli(files.cli, files.model, input, remaining, signal);
        }
        throw new Error("Local transcription failed");
      } finally {
        activeRequests--;
        scheduleIdle();
      }
    }
    return transcribeViaCli(files.cli!, files.model, input, Math.max(1, callDeadline - Date.now()), signal);
  }

  return { availableLocal, localBackend, transcribeLocal, wakeLocal, stopLocal, stopLeftoversLocal };
}

export function availableLocal(): boolean {
  return installation() !== null;
}

export function localBackend(): "server" | "cli" | null {
  const files = installation();
  if (!files) return null;
  return files.server ? "server" : "cli";
}

const shared = createLocalStt();
export const transcribeLocal = shared.transcribeLocal;
export const wakeLocal = shared.wakeLocal;
export const stopLocal = shared.stopLocal;
export const stopLeftoversLocal = shared.stopLeftoversLocal;
