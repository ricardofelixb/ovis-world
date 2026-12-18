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

export async function transcribeLocal(wav: Uint8Array, signal?: AbortSignal): Promise<string> {
  if (!availableLocal()) throw new Error("Local transcription unavailable");
  const { cli, model } = installation();
  try {
    const child = Bun.spawn([cli, "-m", model, "-l", "auto", "-nt", "-np", "-f", "-"], {
      stdin: wav,
      stdout: "pipe",
      stderr: "ignore",
      signal,
    });
    const [code, output] = await Promise.all([child.exited, new Response(child.stdout).text()]);
    if (code === 0 && output.trim()) return output.trim().replace(/\s+/g, " ");
  } catch {
    // Never forward process diagnostics or partial transcripts.
  }
  throw new Error("Local transcription failed");
}
