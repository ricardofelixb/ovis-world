import { chmod, mkdir } from "node:fs/promises";
import { join } from "node:path";
import { voiceInstaller, type VoiceRelease } from "../../src/voice/install";

const sha256 = (bytes: Uint8Array) => new Bun.CryptoHasher("sha256").update(bytes).digest("hex");

// Serves a small release the way GitHub and Hugging Face do. `respond` can replace one file's answer.
export async function fakeDownload(root: string, respond: (path: string, bytes: Uint8Array) => Response | undefined | Promise<Response> = () => undefined, version = "exit 0") {
  const dir = join(root, "voice");
  const build = join(root, "build");
  await mkdir(join(build, "pocket-tts-test"), { recursive: true });
  await Bun.write(join(build, "pocket-tts-test/pocket-tts"), `#!/bin/sh\n${version}\n`);
  await chmod(join(build, "pocket-tts-test/pocket-tts"), 0o755);
  await Bun.$`tar -czf ${build}/engine.tar.gz -C ${build} pocket-tts-test`.quiet();
  const served: Record<string, Uint8Array> = {
    "engine.tar.gz": await Bun.file(join(build, "engine.tar.gz")).bytes(),
    "hub/model.safetensors": Buffer.alloc(300_000, "model"), "hub/embeddings/vera.safetensors": Buffer.from("vera"),
  };
  const requests: string[] = [];
  const server = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch: async request => {
    const path = new URL(request.url).pathname.slice(1);
    requests.push(path);
    return await respond(path, served[path]!) ?? new Response(served[path]);
  } });
  const [archive, ...files] = Object.entries(served).map(([path, bytes]) => ({ path, size: bytes.length, sha256: sha256(bytes), url: server.url + path }));
  const release: VoiceRelease = { folder: "pocket-tts-test", archive: archive!, files };
  const stops: number[] = [];
  const installer = voiceInstaller({ dir, release, stallMs: 300, stop: async () => { stops.push(1); } });
  return { ...installer, dir, release, requests, stops, total: Object.values(served).reduce((sum, bytes) => sum + bytes.length, 0),
    install: (signal = AbortSignal.timeout(5000), progress: (received: number, total: number) => void = () => {}) => installer.install(signal, progress),
    [Symbol.dispose]() { void server.stop(true); } };
}
