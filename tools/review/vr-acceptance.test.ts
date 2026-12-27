import { expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { fixture } from "./vr-test-fixture";
import type { Trace } from "./vr-evidence";

function run(...args: string[]) {
  return Bun.spawnSync(args, { stdout: "pipe", stderr: "pipe" });
}

function approvalFixture(traceChanges?: Partial<Trace>) {
  const { run: route, trace } = fixture();
  mkdirSync("review/out/vr", { recursive: true, mode: 0o700 });
  const dir = `review/out/vr/fixture-${crypto.randomUUID().slice(0, 24)}`;
  mkdirSync(dir, { mode: 0o700 });
  const cleanup = () => rmSync(dir, { force: true, recursive: true });
  try {
    const write = (file: string, value: object) => writeFileSync(`${dir}/${file}`, JSON.stringify(value), { mode: 0o600 });
    write("run.json", route);
    write("input.json", { ...trace, ...traceChanges });
    const imported = run("bash", "tools/vr-session.sh", "--import", dir, `${dir}/input.json`);
    expect(imported.exitCode, imported.stderr.toString()).toBe(0);
    expect(run("bash", "tools/vr-session.sh", "--import", dir, `${dir}/input.json`).exitCode).not.toBe(0);
    const evidence = ["run.json", "trace.json", "summary.json"].map(name => {
      const path = `${dir}/${name}`;
      return { path, sha256: createHash("sha256").update(readFileSync(path)).digest("hex") };
    });
    const approval = { reviewer: { name: "Test fixture only" }, reviewer_kind: "human", evidence_kind: "local-live-test",
      kind: "experience", verdict: "approved", suite: "vr-arrival", graybox: false, build: route.build,
      notes: "Synthetic unit test; not an approval.",
      checklist: Object.fromEntries(["route", "scale", "seated", "standing", "motion", "lighting", "reading",
        "microphone", "confirmation", "spatial_sound", "interruption", "frame_delivery"].map(key => [key, true])), evidence };
    const file = `${dir}/approval.yaml`;
    return { dir, file, approval, write, cleanup,
      base: () => run("tools/review-check.sh", file),
      validate: () => run(process.execPath, "tools/review/vr-acceptance.ts", file) };
  } catch (error) {
    cleanup();
    throw error;
  }
}

test("both validators accept the shape and bind the same run, trace and summary", () => {
  const f = approvalFixture();
  try {
    f.write("approval.yaml", f.approval);
    expect(f.base().exitCode).toBe(0);
    expect(f.validate().exitCode).toBe(0);
    const output = f.validate().stdout.toString();
    expect(output).not.toContain(f.approval.reviewer.name);
    f.write("approval.yaml", { ...f.approval, build: "b".repeat(40) });
    expect(f.validate().exitCode).not.toBe(0);
    f.write("approval.yaml", { ...f.approval, checklist: { route: true } });
    expect(f.validate().exitCode).not.toBe(0);
    f.write("approval.yaml", { ...f.approval, reviewer_kind: "agent", reviewer: { id: "test", model: "test" } });
    expect(f.base().exitCode).toBe(0);
    expect(f.validate().exitCode).not.toBe(0);
    f.write("approval.yaml", { ...f.approval, evidence: f.approval.evidence.slice(1) });
    expect(f.validate().exitCode).not.toBe(0);
    f.write("approval.yaml", { ...f.approval, evidence: [...f.approval.evidence.slice(0, 2), { ...f.approval.evidence[2], sha256: "0".repeat(64) }] });
    expect(f.validate().exitCode).not.toBe(0);
  } finally {
    f.cleanup();
  }
});

test("a synthetic, interrupted, wired, or unverified trace cannot be approved", () => {
  const cases: Partial<Trace>[] = [{ source: "synthetic" }, { interrupted: true }, { transport: "wired" }, { slots: [] },
    { source: "wivrn-feedback", timing: "predicted", slots: [[0, 0, "unknown", [[0, 0]]]] }];
  for (const settings of cases) {
    const f = approvalFixture(settings);
    try {
      f.write("approval.yaml", f.approval);
      expect(f.base().exitCode).toBe(0);
      expect(f.validate().exitCode).not.toBe(0);
    } finally {
      f.cleanup();
    }
  }
});

test("a forged passing summary cannot approve a failing trace even after rehashing", () => {
  const f = approvalFixture({ interrupted: true });
  try {
    const summary = JSON.parse(readFileSync(`${f.dir}/summary.json`, "utf8"));
    f.write("summary.json", { ...summary, delivery: "pass" });
    f.approval.evidence[2].sha256 = createHash("sha256").update(readFileSync(`${f.dir}/summary.json`)).digest("hex");
    f.write("approval.yaml", f.approval);
    expect(f.base().exitCode).toBe(0);
    expect(f.validate().exitCode).not.toBe(0);
  } finally {
    f.cleanup();
  }
});
