import { accessSync, constants, statSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";

function installation() {
  const xdg = process.env.XDG_DATA_HOME;
  const root = xdg && isAbsolute(xdg) ? xdg : join(homedir(), ".local/share");
  const dir = join(root, "ovis-world/local-stt");
  const cli = join(dir, "whisper-cli");
  const model = join(dir, "ggml-base.bin");
  try {
    accessSync(cli, constants.X_OK);
    accessSync(model, constants.R_OK);
    const weights = statSync(model);
    if (statSync(cli).isFile() && weights.isFile() && weights.size > 0) return { cli, model };
  } catch {
    // Missing or inaccessible local files mean the option isn't installed.
  }
  return null;
}

export function availableLocal(): boolean {
  return installation() !== null;
}

const maxPCM = 60 * 16_000 * 2;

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
      if (!format || data || !size || size % 2 || size > maxPCM) throw invalid;
      data = file.subarray(pos, end);
    }
    pos = next;
  }
  if (!format || !data) throw invalid;
  return { format, data };
}

function checkedWav(input: Uint8Array): Buffer {
  if (input.byteLength < 46 || input.byteLength > maxPCM + 4096) throw new Error("Invalid local WAV");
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

export async function transcribeLocal(wav: Uint8Array, signal?: AbortSignal): Promise<string> {
  if (signal?.aborted) throw new DOMException("Transcription cancelled", "AbortError");
  const input = checkedWav(wav);
  const files = installation();
  if (!files) throw new Error("Local transcription unavailable");
  const { cli, model } = files;
  try {
    // v1.8.4 otherwise inherits '-' as the output basename and disables live stdout.
    // No file format is enabled, so only the normal stdout callback writes text.
    const args = [cli, "-m", model, "-l", "auto", "-nt", "-np", "-of", "/dev/null", "-f", "-"];
    const child = Bun.spawn(args, {
      stdin: input,
      stdout: "pipe",
      stderr: "ignore",
      signal,
      timeout: 60_000,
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
