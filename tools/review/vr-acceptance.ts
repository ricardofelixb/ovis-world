import assert from "node:assert/strict";
import { readFileSync, statSync } from "node:fs";
import { basename, dirname } from "node:path";
import { isDeepStrictEqual } from "node:util";
import { evidenceFile, jsonFile, mapping, runDirectory } from "./vr-evidence";
import { summarize } from "./vr-session";

const checklist = ["route", "scale", "seated", "standing", "motion", "lighting", "reading", "microphone",
  "confirmation", "spatial_sound", "interruption", "frame_delivery"];

function checkApproval(path: string) {
  assert(basename(path) === "approval.yaml", "Use the wearer's approval.yaml in the VR run directory.");
  const dir = runDirectory(dirname(path));
  assert(path === `${dir}/approval.yaml`, "Use the exact repository-relative approval path.");
  const file = evidenceFile(path);
  const info = statSync(file);
  assert(info.isFile() && info.size <= 16384, "Expected a small local approval file.");
  let review: unknown;
  try { review = Bun.YAML.parse(readFileSync(file, "utf8")); }
  catch { throw new Error("Invalid approval YAML."); }
  mapping(review);
  assert(review.reviewer_kind === "human" && review.evidence_kind === "local-live-test" &&
    review.kind === "experience" && review.suite === "vr-arrival", "A human wearer's local-live-test VR arrival review is required.");
  const checks = review.checklist;
  mapping(checks);
  assert(checklist.every(key => checks[key] === true), "The wearer checklist is incomplete or not passing.");
  const required = new Set([`${dir}/run.json`, `${dir}/trace.json`, `${dir}/summary.json`]);
  assert(Array.isArray(review.evidence) && review.evidence.length === required.size, "Bind the run, trace and summary by SHA-256.");
  for (const entry of review.evidence) {
    mapping(entry);
    assert(typeof entry.path === "string" && required.delete(entry.path), "Evidence must bind the three files from this run exactly once.");
  }
  const replay = summarize(jsonFile(evidenceFile(`${dir}/run.json`), 4096), jsonFile(evidenceFile(`${dir}/trace.json`)));
  assert(isDeepStrictEqual(replay, jsonFile(evidenceFile(`${dir}/summary.json`), 32768)), "Summary does not match the run and trace.");
  assert(review.build === replay.run.build, "Approval build does not match the run.");
  assert(replay.delivery === "pass", `Wireless delivery has not passed: ${replay.delivery}.`);
  // Reuse the generic review's verdict, reviewer and digest checks after bounding the inputs.
  const generic = Bun.spawnSync(["tools/review-check.sh", path], { stdout: "ignore", stderr: "ignore" });
  assert(generic.exitCode === 0, "Review metadata or SHA-256 check failed. Run tools/review-check.sh for details.");
}

try {
  assert(process.argv.length === 3, "Usage: bun tools/review/vr-acceptance.ts <approval.yaml>");
  checkApproval(process.argv[2]);
  console.log("Verified VR arrival evidence and wearer approval.");
} catch (error) {
  console.error(error instanceof Error ? error.message : "VR approval check failed.");
  process.exitCode = 1;
}
