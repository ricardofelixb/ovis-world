import { homedir } from "node:os";
import { join } from "node:path";
import { createHttpTransport, createNativeClient, isOvisError, type HttpTransportOptions } from "@ovis/sdk/core";

type Environment = Record<string, string | undefined>;

export async function configuredHost(env: Environment = process.env): Promise<HttpTransportOptions> {
  const dir = env.XDG_CONFIG_HOME || (process.platform === "win32" && env.APPDATA)
    || join(homedir(), process.platform === "darwin" ? "Library/Application Support" : ".config");
  const file = Bun.file(join(dir, "ovis-world/config.json"));
  if (!await file.exists()) throw new Error("Ovis URL not configured");
  const { url, token_env } = await file.json();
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
