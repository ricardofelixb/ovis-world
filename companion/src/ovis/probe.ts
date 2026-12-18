import type { OvisTransport } from "@ovis/sdk/core";
import { connect } from "./connect";

// Read the initial greeting, without subscribing, claiming a role or attaching.
async function greeting(transport: OvisTransport, signal: AbortSignal) {
  const socket = transport.openSocket("/ws");
  try {
    return await new Promise<string[]>((resolve, reject) => {
      signal.addEventListener("abort", () => reject(signal.reason), { once: true });
      socket.onerror = socket.onclose = () => reject(new Error("No Ovis greeting"));
      socket.onmessage = ({ data }) => {
        try {
          const { type, features } = JSON.parse(String(data));
          if (type !== "features" || !Array.isArray(features) || !features.every(f => typeof f === "string" && /^[a-z0-9/-]+$/.test(f))) {
            throw new Error("Invalid Ovis greeting");
          }
          resolve(features.sort());
        } catch (error) { reject(error); }
      };
    });
  } finally {
    socket.close();
  }
}

async function probe() {
  const signal = AbortSignal.timeout(10_000);
  const link = await connect("local", process.env, signal);
  if (link.state !== "connected") throw new Error(link.state);
  const response = await link.transport.fetch("/api/health", { signal, redirect: "error" });
  const health = await response.json();
  if (!response.ok || !health || typeof health !== "object" || !("version" in health)) throw new Error("Invalid health response");
  const { version } = health;
  if (typeof version !== "string" || !/^v?\d+\.\d+\.\d+[\w.+-]*$/.test(version)) throw new Error("Invalid version");
  const features = await greeting(link.transport, signal);
  return { version, features, roster_count: link.sessions.length };
}

const args = Bun.argv.slice(2);
if (args.length !== 1 || args[0] !== "--read-only") {
  console.log("Usage: tools/ovis-probe.sh --read-only\nReads version, features and roster count using ovis-world/config.json.");
  if (args.length !== 1 || args[0] !== "--help") process.exitCode = 2;
} else {
  try {
    console.log(JSON.stringify(await probe()));
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    console.error(["Ovis URL not configured", "Ovis needs a token"].includes(message) ? message : "Ovis read-only probe failed");
    process.exitCode = 1;
  }
}
