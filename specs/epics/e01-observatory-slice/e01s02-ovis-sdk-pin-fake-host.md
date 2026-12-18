# e01s02: Pinned Ovis SDK and a scenario-driven fake Ovis host

## 1. Identity

- Story: e01s02 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P0 · BCPs: 6 · Depends on: e01s01
- Tasks ledger: `e01s02-tasks.yaml` · Story verify: `tools/check.sh companion`

## 2. User story

As the companion's author, I want the real private Ovis SDK pinned by commit and a fake Ovis host that speaks the same frames, so World is testable without live agents and never copies Ovis code.

## 3. Context

- @ovis/sdk, @ovis/protocol, @ovis/crypto and @ovis/ghostty-wasm are private 0.0.0 workspace packages (MIT) in ricardofelixb/ovis. @ovis/sdk also depends on @ovis/fap-link and @ovis/hc. crypto needs @noble/ciphers 2.4.0, @noble/curves 2.5.0, @noble/hashes 2.5.0, base64-js 1.5.1 and tweetnacl 1.0.3.
- Fork HEAD at planning: a422cfa0d057a4aef741eca3bcd45bafc8513ee2. Key APIs: packages/sdk/core.ts createNativeClient({url, token}, machineId), packages/sdk/sessions.ts LiveSession/SessionHandle, packages/sdk/channel.ts OvisChannel, packages/protocol/socket-frames.ts frames.

## 4. Scope delta (ADDED)

- tools/pins/ovis.lock (repo URL, commit, package paths, tree sha256) and tools/fetch-ovis.sh (sparse fetch or `git archive` from a local clone, read-only) into gitignored companion/vendor/ovis/
- companion/tsconfig paths mapping @ovis/* to the vendor tree, and exact third-party versions matching the pinned fork lockfile
- companion/src/ovis/: the only module tree allowed to import @ovis/*, enforced by companion/test/boundaries.test.ts
- companion/src/ovis/connect.ts: reads the Ovis URL from local user config only (`<user config dir>/ovis-world/config.json`, never committed, never defaulted to a host name) and passes an optional token (config `token_env` naming OVIS_TOKEN or OVIS_DEVICE_TOKEN) to createNativeClient. Without a token it connects with whatever access the host grants the network (read-only roster over Ricardo's authorized Tailscale network was already tested by the conductor)
- companion/test/fake-ovis/: a Bun.serve fake host (HTTP + WS) typed against the pinned protocol types, driven by contracts/scenarios/*.yaml timelines
- contracts/scenarios/: night-shift.yaml (one blocked, one working, one done-unseen), reconnect.yaml, runtime-move.yaml, session-switch.yaml, unconfirmed-identity.yaml, send-errors.yaml, prompt-card.yaml
- tools/ovis-probe.sh: a read-only live probe (features, version, roster count) for manual use against vps

## 5. Dependencies and packages

- [OK] @ovis/sdk, @ovis/protocol, @ovis/crypto, @ovis/ghostty-wasm, @ovis/fap-link, @ovis/hc at the pinned commit (MIT, Ricardo's own fork)
- [OK] @noble/ciphers 2.4.0, @noble/curves 2.5.0, @noble/hashes 2.5.0, base64-js 1.5.1, tweetnacl 1.0.3 (exact pins)
- [OK] yaml parser for scenarios: `yaml` (ISC), exact pin

## 6. Impact: dependents and test gaps

- Dependents: e01s03 world model, e01s04 integration tests, e01s14–e01s19 behaviour tests all run on the fake host.
- Fork tests that define the real contract and are mirrored by fake-host contract cases: packages/sdk/sessions.test.ts:68–73, packages/sdk/submit.test.ts:43–115, apps/host/terminal/watch.contract.test.ts, apps/host/api.contract.test.ts:3401–3407 (observer attach without resize), packages/sdk/machine-events.test.ts:143–155,188–210.
- Test gap: the fork has no tests for an external client's selection, reconnect, prompt, terminal lifecycle or voice flows. The fake host's contract suite is where World covers them.
- Drift risk: the fake host can diverge from the real host. Mitigations are typing against pinned protocol types, running the real SDK client against the fake host, and the read-only live probe.

## 7. Design

- The fake host implements only what World uses: GET /api/machines, the session roster and events, `features` (both an hc-style set WITHOUT `watch` and a pty-cli set with it), pane-status, `role {mode:'observe'}` → `role-ack`, `attach {flow_control:'ack'}` → `pane-geometry` + `pty-data` with `flow {stream_id, offset}`, `pty-ack` accounting with a 4008 slow-consumer close, `detach`, `read_only` error frames for input/keys/resize from an observer, conversation-changed, prompt-changed with GET /api/pane/prompt, send receipts including pending_target_changed, session_target_unsupported and outcome_unknown, POST /api/voice/transcribe NDJSON, POST /api/speech WAV, and POST /api/seen returning 403. It can run with or without a required token.
- It records every inbound frame and request so tests can assert absences (no attach, no resize, no keys, no untargeted send).
- Scenarios are timelines of `at_ms` steps (emit frame, change roster, drop socket, expect request), so companion and game integration tests share them.

Reason for Depth:
- Fake host instead of mocking the SDK: mocking SDK functions would test our assumptions, not the wire. Running the real pinned SDK client against a wire-level fake catches protocol drift at the pinned commit.
- Vendor-by-fetch instead of copying: keeps Ovis ownership in the Ovis repo (cross-repo X1 asks for a versioned package later).

## 8. Interfaces and data

- `startFakeOvis(scenario): Promise<{url, token, log, advance(ms), close()}>`
- Scenario schema: contracts/scenarios/schema.json

## 9. Quality bar

- Every fake-host route cites the fork file it mirrors in a comment, with the pinned commit.

## 10. Performance budget

- The fake host replays a 10-minute scenario in under 5 s with a virtual clock.

## 11. Comfort, accessibility and privacy

- Scenarios contain synthetic text only. No real terminal content or tokens are committed.

## 12. Failure modes

- Pinned commit unreachable: fetch-ovis.sh fails with the commit and suggests OVIS_SRC=<local clone>.
- Vendor tree hash mismatch: the fetch fails, and nothing builds against a modified SDK.

## 13. Cross-platform

- tools/fetch-ovis.sh is Linux-first, and the companion's runtime code has no shell-outs.

## 14. Test strategy

Automated evidence:
- bun test --cwd companion test/fake-ovis
- bun test --cwd companion test/boundaries.test.ts
- tools/fetch-ovis.sh --verify

Manual acceptance:
- verify-script: the implementing agent runs `tools/ovis-probe.sh --read-only` against the Ovis URL in local user config (no token unless configured) and writes the feature list to review/approvals/e01s02-live-probe.yaml with evidence_kind local-live-test. If the URL isn't configured, the record says so and the story still passes on automated evidence.

## 15. Steps

1. Write tools/pins/ovis.lock and tools/fetch-ovis.sh, fetch the pinned packages and verify the tree hash → verify: `tools/fetch-ovis.sh --verify`
2. Map @ovis/* in companion/tsconfig, pin the third-party closure, typecheck a minimal import of createNativeClient → verify: `bun run --cwd companion typecheck`
3. Add the import-boundary test so only companion/src/ovis imports @ovis/* → verify: `bun test --cwd companion test/boundaries.test.ts`
4. Build the fake host and the scenario loader with the seven scenarios → verify: `bun test --cwd companion test/fake-ovis`
5. Run the real pinned SDK (sessions.list, events, send with target) against the fake host → verify: `bun test --cwd companion test/fake-ovis/sdk-contract.test.ts`
6. Add the read-only live probe → verify: `bun run --cwd companion probe --help`

## 16. Out of scope

- Changing the Ovis repo, publishing packages, or vendoring files into git.

## 17. Acceptance criteria

- **AC1.** `tools/fetch-ovis.sh --verify` reproduces the vendor tree from tools/pins/ovis.lock, and a modified vendor file fails verification.
- **AC2.** No file in the repo contains copied Ovis source. companion/vendor is gitignored.
- **AC3.** Only files under companion/src/ovis import @ovis/*. The boundary test fails on a violation.
- **AC4.** The real pinned SDK lists sessions, follows events and sends with a target against the fake host. A send whose target no longer matches gets `pending_target_changed`.
- **AC5.** The fake host records frames, so tests can assert that no attach, resize, keys or untargeted send occurred.
- **AC6.** All seven scenarios load and replay deterministically (the same frame log on two runs).
- **AC7.** The Ovis URL comes only from local user config. With no token configured, read-only roster access works against the fake host in its no-token mode, and a host that demands a token yields a clear 'Ovis needs a token' link state.
- **AC8.** The fake host advertises an hc-style feature set without `watch`, and the pinned SDK still connects and lists sessions.

## 18. Verification Script (Step-by-Step)

1. Run `tools/check.sh companion` and confirm exit 0.
2. Edit one vendored file, run `tools/fetch-ovis.sh --verify`, confirm failure, then refetch.
3. verify-script: run the live probe read-only and write review/approvals/e01s02-live-probe.yaml with evidence_kind local-live-test, or record that no Ovis URL is configured.

## 19. Risks

- P0: The SDK's transitive imports (fap-link, hc) pull in Node APIs Bun lacks. Mitigation: step 2 typechecks and runs a minimal client first and records any gap as a cross-repo note.
- The fake host drifts from the real host after an Ovis update. Mitigation: re-pin, rerun the contract suite, and use the live probe.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: the fake host implements only the routes and frames World uses; it is not a general Ovis emulator
