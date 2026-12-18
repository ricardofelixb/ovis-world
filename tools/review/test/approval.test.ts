import { expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

const cwd = resolve(import.meta.dir, "../../..");

test("an agent's slice cannot inherit stale evidence or a human sign-off", () => {
  const dir = mkdtempSync(`${cwd}/review/approvals/package-`);
  const record = `${dir}/slice.yaml`;
  const entry = (file: string) => ({ path: file.slice(cwd.length + 1), sha256: createHash("sha256").update(readFileSync(file)).digest("hex") });
  const base = { reviewer: { id: "agent-test", model: "test-model" }, reviewer_kind: "agent", evidence_kind: "local-live-test",
    kind: "experience", suite: "slice", verdict: "approved", checklist: { verified: true }, graybox: false, notes: "fixture" };
  try {
    const data = `${dir}/timing.csv`, child = `${dir}/native.yaml`;
    writeFileSync(data, "frame,ms\n1,8\n");
    const evidence = [entry(data)];
    function check(change = {}) {
      writeFileSync(child, Bun.YAML.stringify({ ...base, evidence, ...change }));
      writeFileSync(record, Bun.YAML.stringify({ ...base, evidence: [entry(child)] }));
      return Bun.spawnSync(["bash", "tools/review-check.sh", record], { cwd }).exitCode;
    }
    expect(check()).toBe(0);
    expect(check({ reviewer_kind: "human", reviewer: { name: "fixture" } })).toBe(1);
    expect(check({ verdict: "changes" })).toBe(1);
    writeFileSync(data, "frame,ms\n1,17\n");
    expect(check()).toBe(1);
  } finally {
    rmSync(dir, { recursive: true });
  }
});

test("review-check binds an honest approval to every byte, even after a graybox file is renamed", () => {
  mkdirSync(`${cwd}/review/out`, { recursive: true });
  const dir = mkdtempSync(`${cwd}/review/out/approval-`);
  const record = `${dir}/approval.yaml`;
  const path = `${dir.slice(cwd.length + 1)}/copy.png`;
  const png = readFileSync(`${cwd}/review/baselines/harness/arrival.png`);
  const sha256 = createHash("sha256").update(png).digest("hex");
  const reviewer = { id: "agent-test", model: "test-model" };
  const evidence = [{ path, sha256 }];
  const approval = {
    reviewer, reviewer_kind: "agent", evidence_kind: "agent-inspection", kind: "legibility",
    suite: "fixture", verdict: "approved", checklist: { readable: true }, graybox: false,
    notes: "Synthetic validator test", inspected: "copy.png", not_inspected: "motion", evidence,
  };
  function check(change = {}) {
    writeFileSync(record, Bun.YAML.stringify({ ...approval, ...change }));
    return Bun.spawnSync(["bash", "tools/review-check.sh", record], { cwd }).exitCode;
  }
  try {
    writeFileSync(`${cwd}/${path}`, png);
    expect(check()).toBe(0);
    for (const change of [
      { verdict: "changes" }, { reviewer_kind: "human" }, { reviewer: { ...reviewer, id: "Ricardo" } },
      { reviewer: { ...reviewer, name: "ricardo" } }, { reviewer: { id: "agent" } },
      { evidence: [] }, { checklist: {} }, { checklist: { readable: false } }, { notes: "" },
      { evidence: [...evidence, { path: "missing.png", sha256 }] },
      { kind: "art", graybox: true }, { kind: "experience", evidence: [{ path, sha256, graybox: true }] },
      { kind: "art" }, { kind: "experience" },
    ]) expect(check(change), JSON.stringify(change)).toBe(1);
    png[100] ^= 1;
    writeFileSync(`${cwd}/${path}`, png);
    expect(check()).toBe(1);
  } finally {
    rmSync(dir, { recursive: true });
  }
});
