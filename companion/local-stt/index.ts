import { accessSync, constants, statSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";

function installation() {
  const xdg = process.env.XDG_DATA_HOME;
  const root = xdg && isAbsolute(xdg) ? xdg : join(homedir(), ".local/share");
  const dir = join(root, "ovis-world/local-stt");
  return { cli: join(dir, "whisper-cli"), model: join(dir, "ggml-base.bin") };
}

export function availableLocal(): boolean {
  const { cli, model } = installation();
  try {
    accessSync(cli, constants.X_OK);
    accessSync(model, constants.R_OK);
    const weights = statSync(model);
    return statSync(cli).isFile() && weights.isFile() && weights.size > 0;
  } catch {
    return false;
  }
}

const maxPCM = 30 * 16_000 * 2;

// Snapshot before validation so the caller can reuse its capture buffer.
function checkedWav(input: Uint8Array): Buffer {
  const invalid = new Error("Invalid local WAV");
  if (input.byteLength < 46 || input.byteLength > maxPCM + 4096) throw invalid;
  const file = Buffer.from(input);
  if (file.toString("latin1", 0, 4) !== "RIFF" || file.readUInt32LE(4) !== file.length - 8 ||
      file.toString("latin1", 8, 12) !== "WAVE") throw invalid;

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
      const fmt = file.subarray(pos + 8, end);
      if (format || size !== 16 || fmt.readUInt16LE(0) !== 1 || fmt.readUInt16LE(2) !== 1 ||
          fmt.readUInt32LE(4) !== 16_000 || fmt.readUInt32LE(8) !== 32_000 ||
          fmt.readUInt16LE(12) !== 2 || fmt.readUInt16LE(14) !== 16) throw invalid;
      format = file.subarray(pos, end);
    } else if (id === "data") {
      if (!format || data || !size || size % 2 || size > maxPCM) throw invalid;
      data = file.subarray(pos, end);
    }
    pos = next;
  }
  if (!format || !data) throw invalid;
  // Forward only format and audio, never encoder metadata.
  if (file.length === 12 + format.length + data.length) return file;
  const clean = Buffer.concat([file.subarray(0, 12), format, data]);
  clean.writeUInt32LE(clean.length - 8, 4);
  return clean;
}

export async function transcribeLocal(wav: Uint8Array, signal?: AbortSignal): Promise<string> {
  if (signal?.aborted) throw new DOMException("Transcription cancelled", "AbortError");
  const input = checkedWav(wav);
  if (!availableLocal()) throw new Error("Local transcription unavailable");
  const { cli, model } = installation();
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
