import { homedir } from "node:os";
import { join } from "node:path";
import { createNativeClient, type HttpTransportOptions } from "@ovis/sdk/core";

type Environment = Record<string, string | undefined>;

export async function configuredHost(env: Environment = process.env): Promise<HttpTransportOptions> {
  const dir = env.XDG_CONFIG_HOME || env.APPDATA || join(homedir(), process.platform === "darwin" ? "Library/Application Support" : ".config");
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

export async function connect(machineId = "local", env?: Environment) {
  return createNativeClient(await configuredHost(env), machineId);
}
