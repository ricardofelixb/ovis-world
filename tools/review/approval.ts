import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync, realpathSync, statSync } from "node:fs";

function text(value: unknown) {
  return typeof value === "string" && value.trim().length > 0;
}

function record(value: unknown): asserts value is Record<string, unknown> {
  assert(value && typeof value === "object" && !Array.isArray(value), "Expected a mapping");
}

function validate(review: unknown, agentOnly = false) {
  record(review);
  const { reviewer, reviewer_kind, evidence_kind, kind, checklist, evidence, graybox } = review;
  assert(review.verdict === "approved", "Verdict must be approved");
  assert(text(review.suite) && text(review.notes), "Missing suite or notes");
  assert(["art", "motion", "audio", "legibility", "experience"].some(k => k === kind), "Invalid review kind");
  assert(["agent-inspection", "automated", "local-live-test"].some(k => k === evidence_kind), "Invalid evidence kind");
  record(reviewer);
  if (agentOnly) assert(reviewer_kind === "agent", "An agent package requires agent reviews");
  if (reviewer_kind === "agent") {
    assert(Object.keys(reviewer).length === 2 && text(reviewer.id) && text(reviewer.model), "Expected agent id and model");
    assert(!/ricardo|human/i.test(`${reviewer.id} ${reviewer.model}`), "Agent cannot claim human identity");
  } else {
    assert(reviewer_kind === "human" && Object.keys(reviewer).length === 1 && text(reviewer.name), "Expected human name only");
    assert(evidence_kind !== "agent-inspection", "Agent inspection requires an agent reviewer");
  }
  if (evidence_kind === "agent-inspection") {
    assert(text(review.inspected) && text(review.not_inspected), "Describe inspection and limits");
  }
  record(checklist);
  assert(Object.keys(checklist).length && Object.entries(checklist).every(([item, ok]) => text(item) && ok === true),
    "Expected a nonempty passing checklist");
  const art = kind === "art" || kind === "experience";
  assert(typeof graybox === "boolean" && !(art && graybox), "Missing or invalid graybox attestation");
  assert(Array.isArray(evidence) && evidence.length, "Missing evidence");
  for (const file of evidence) {
    record(file);
    const { path, sha256 } = file;
    assert(typeof path === "string" && text(path) && realpathSync(path) === `${process.cwd()}/${path}`,
      `Use a repository-relative evidence path: ${path}`);
    assert(statSync(path).isFile(), `Not a file: ${path}`);
    const bytes = readFileSync(path);
    assert(bytes.length && createHash("sha256").update(bytes).digest("hex") === sha256, `SHA256 mismatch: ${path}`);
    if (/^review\/approvals\/.*\.ya?ml$/.test(path)) {
      validate(Bun.YAML.parse(bytes.toString()), reviewer_kind === "agent");
    }
    if (art) {
      assert((file.graybox ?? false) === false && !bytes.includes("ovis:graybox") && !/^(harness|harness-orbit)$/.test(String(review.suite)),
        `Graybox evidence: ${path}`);
    }
  }
}

try {
  assert(Bun.argv.length === 3, "Usage: tools/review-check.sh <approval.yaml>");
  validate(Bun.YAML.parse(readFileSync(Bun.argv[2], "utf8")));
  console.log(`Verified ${Bun.argv[2]}`);
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
}
