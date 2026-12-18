import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { startFakeOvis } from "../fake-ovis";
import { desktop } from "./desktop";

type Sample = { seconds: number; game: number; companion: number; median: number; p95: number };

// Compare like windows, not individual slow frames. 5% is the sustained
// frame-time drift tolerance. Memory uses the initial and final RSS directly.
export function assess(samples: Sample[], seconds: number) {
  const first = samples[0]!, last = samples.at(-1)!;
  function drift(key: "median" | "p95") {
    const size = Math.max(1, Math.floor(samples.length / 5));
    const mean = (rows: Sample[]) => rows.reduce((sum, s) => sum + s[key], 0) / size;
    return mean(samples.slice(-size)) / mean(samples.slice(0, size)) - 1;
  }
  const game = last.game / first.game - 1, companion = last.companion / first.companion - 1;
  const median = drift("median"), p95 = drift("p95");
  return { game, companion, median, p95, pass: first.seconds < 1 && last.seconds >= seconds &&
    samples.length >= seconds / 60 + 1 && game < 0.1 && companion < 0.1 && median <= 0.05 && p95 <= 0.05 };
}

function rss(pid: number) {
  return Number(/^VmRSS:\s+(\d+)/m.exec(readFileSync(`/proc/${pid}/status`, "utf8"))![1]);
}

if (import.meta.main) {
  const seconds = Number(Bun.argv[2]);
  assert(Number.isSafeInteger(seconds) && seconds > 0);
  const fake = await startFakeOvis("night-shift");
  let tick = 0;
  const churn = setInterval(() => {
    fake.advance(500);
    fake.emit({ type: "pty-data", pane_id: "p1", data: `Survey ${++tick} complete\r\n` });
    if (tick % 10 === 0) fake.emit({ type: "pane-status", pane_id: "p2", agent_status: tick % 20 ? "working" : "done" });
  }, 500);
  const samples: Sample[] = [];
  try {
    await desktop("soak", fake.url, (seconds + 90) * 1000, (line, pid, child) => {
      if (!line.startsWith("SAMPLE ")) return;
      const sample = { ...JSON.parse(line.slice(7)), game: rss(pid), companion: rss(child) };
      samples.push(sample);
      console.log(JSON.stringify(sample));
    }, [String(seconds)]);
    const result = assess(samples, seconds);
    const attaches = fake.log.frames.filter(f => f.type === "attach").length;
    console.log(JSON.stringify({ ...result, attaches, tick }));
    assert(result.pass && tick >= seconds && attaches >= Math.ceil(seconds / 60));
  } finally {
    clearInterval(churn);
    await fake.close();
  }
}
