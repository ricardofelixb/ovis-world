import type { VoiceConfig } from "../voice/dictation";
import { configDirectory } from "../platform/config";
import { join } from "node:path";
import { createHttpTransport, createNativeClient, isOvisError, type HttpTransportOptions } from "@ovis/sdk/core";

type Environment = Record<string, string | undefined>;

export async function configuredHost(env: Environment = process.env): Promise<HttpTransportOptions> {
  const dir = configDirectory(env);
  const file = Bun.file(join(dir, "ovis-world/config.json"));
  if (!await file.exists()) throw new Error("Ovis URL not configured");
  return hostOptions(await file.json(), env);
}

function hostOptions({ url, token_env }: { url?: unknown; token_env?: unknown }, env: Environment): HttpTransportOptions {
  if (typeof url !== "string" || !URL.canParse(url)) throw new Error("Ovis URL not configured");
  const host = new URL(url);
  if (host.username || host.password || host.search || host.hash || !["http:", "https:"].includes(host.protocol)) {
    throw new Error("Invalid Ovis URL");
  }
  switch (token_env) {
    case undefined: return { url };
    case "OVIS_TOKEN": return { url, token: env.OVIS_TOKEN || undefined };
    case "OVIS_DEVICE_TOKEN": return { url, deviceToken: env.OVIS_DEVICE_TOKEN || undefined };
    default: throw new Error("Invalid Ovis token_env");
  }
}

// Never forward a VPS credential to a local owner. Both endpoints are
// explicit and independent. An absent preference is strictly offline.
export async function configuredVoice(config: HttpTransportOptions | null, env: Environment = process.env): Promise<VoiceConfig> {
  const file = Bun.file(join(configDirectory(env), "ovis-world/config.json"));
  const settings = await file.json().catch(() => ({}));
  const via = settings.transcribe_via ?? "offline";
  if (via === "offline" || via === "off") return { via };
  if (via === "local-owner") {
    const owner = hostOptions(settings.local_owner ?? {}, env);
    if (!["localhost", "127.0.0.1", "[::1]"].includes(new URL(owner.url).hostname)) return { via };
    return { via, host: createHttpTransport(owner).fetch };
  }
  if (via === "vps" || via === "auto") return { via, host: config ? createHttpTransport(config).fetch : undefined };
  return { via: "off" };
}

export async function connect(machineId = "local", env?: Environment, signal?: AbortSignal) {
  const transport = createHttpTransport(await configuredHost(env));
  const client = createNativeClient({ transport }, machineId);
  try {
    const sessions = await client.sessions.list({ signal });
    return { state: "connected", client, transport, sessions } as const;
  } catch (error) {
    if (isOvisError(error) && (error.kind === "unauthorized" || error.code === "token_required")) {
      return { state: "Ovis needs a token" } as const;
    }
    throw error;
  }
}
