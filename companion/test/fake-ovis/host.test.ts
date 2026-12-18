import { expect, test } from "bun:test";
import { startFakeOvis } from "./index";

async function open(url: string) {
  const ws = new WebSocket(url.replace(/^http/, "ws") + "/ws");
  const frames = new ReadableStream({
    start(controller) {
      ws.onmessage = event => controller.enqueue(JSON.parse(event.data));
      ws.onclose = () => controller.close();
    },
  }).getReader();
  const next = async () => (await frames.read()).value;
  const features = await next();
  expect(await next()).toMatchObject({ type: "snapshot" });
  return { ws, features, next, send: (frame: unknown) => ws.send(JSON.stringify(frame)) };
}

test("each ten-minute timeline produces the same wire log twice without sleeping", async () => {
  async function replay(name: string) {
    const host = await startFakeOvis(name);
    try {
      const { features } = await open(host.url);
      expect(features.features.includes("watch")).toBe(name === "reconnect");
      expect((await fetch(host.url + "/api/machines")).ok).toBeTrue();
      host.advance(600_000);
      return host.log;
    } finally {
      await host.close();
    }
  }
  for (const name of ["night-shift", "reconnect", "runtime-move", "session-switch", "unconfirmed-identity", "send-errors", "prompt-card"]) {
    expect(await replay(name)).toEqual(await replay(name));
  }
}, 5000);
