# e01s15: Focused read-only live terminal on the hero monitor

## 1. Identity

- Story: e01s15 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P0 · BCPs: 8 · Depends on: e01s04, e01s11, e01s14
- Tasks ledger: `e01s15-tasks.yaml` · Story verify: `tools/check.sh terminal`

## 2. User story

As Ricardo sitting at the guest stool, I want to read my agent's actual terminal live and crisp on its monitor, exactly as it is, without World ever resizing it or taking input, so I can see what it's doing and stay safe.

## 3. Context

- Corrected at Ovis a422cfa0d: apps/host/core/server-core.ts:155 `watchable: () => capabilities().attach === "pty-cli"`, so a herdr-core (`hc`) host never advertises `watch`. World must not require it.
- Observe-role attach (packages/protocol/socket-frames.ts header :12–45): `role {mode:"observe"}` demotes the connection server-side; input/keys/resize then answer a `read_only` error frame and attaching never resizes the shared pty. The observer adopts `pane-geometry {pane_id, cols, rows}` (:337). `attach {pane_id, cols, rows, flow_control:"ack"}` (:96) opts into credit; `pty-data.flow {stream_id, offset}` counts cumulative payload and `pty-ack {pane_id, stream_id, offset}` (:211) is sent after the bytes are parsed, never on receipt or reconnect. Slow consumers are closed with 4008 and need an explicit reopen. `detach {pane_id}` (:97). The client re-sends its role before the attach replay on reconnect. setRole observe releases fit (apps/host/core/server-core.ts:150–153).
- apps/host/api.contract.test.ts:3483 'never resizes the shared pty for an observe connection, and read-only frames answer input, keys and resize': the observer sends role, waits for role-ack, attaches and adopts the geometry.
- The SDK has no observe-attach helper (cross-repo X2), so companion/src/ovis/observe.ts opens an OvisChannel (packages/sdk/channel.ts:108), calls setRole('observe') (:167), waits for role-ack and sends the documented frames.
- packages/ghostty-wasm GhosttyEngine (engine.ts:36) parses VT. rows.ts:43 drawRows draws dirty rows. types.ts:38 EngineCell {text, width, flags, fg, bg}. apps/host/fixtures has 379 recorded agent screens for offline tests.

## 4. Scope delta (ADDED)

- companion/src/ovis/observe.ts: one observe-role channel; per focus: role-ack gate → `attach {flow_control:'ack'}` with a provisional grid → adopt `pane-geometry` → stream; `pty-ack` after the Ghostty parse; `detach` on blur; on reconnect re-send role and wait for role-ack before re-attaching; explicit reopen after a 4008 close. The `watch` frame is never required and isn't used in e01
- companion/src/terminal/: GhosttyEngine per focused pane sized to the adopted geometry, dirty-row diffing, latest-wins coalescing at ≤ 30 Hz, IPC `desk.terminal.grid`/`rows` with cells (text, width, fg, bg, flags) and cursor
- game/core/terminal/terminal_view.gd: SubViewport text grid renderer with JetBrains Mono (OFL) MSDF font, 24-bit colour, bold/italic/underline/inverse, wide chars, cursor, rendered at 2× texel density onto monitor_surface with mipmaps and anisotropic filtering, letterboxed to the adopted geometry
- tools/legibility.sh: renders fixture screens through the full pipeline at the guest-stool shot, OCRs with tesseract and scores character accuracy against the fixture text
- tools/latency-trace.sh: fake-host injects timestamped bytes and measures time to the presented frame (Godot frame-post-draw stamp)
- Focus lifecycle: focus.set attaches (observe) to that pane only; blur, leaving focus or switching desks detaches within 1 s; a pane change (runtime move, session switch) detaches the old pane, attaches the new one and shows 'Session changed' until data arrives

## 5. Dependencies and packages

- [OK] @ovis/ghostty-wasm (MIT, pinned)
- [OK] JetBrains Mono (OFL-1.1)
- [OK] tesseract and ImageMagick (present, tools only)

## 6. Impact: dependents and test gaps

- Dependents: e01s13 typing intensity (byte rate), e01s16 focus framing, e01s18 confirm card placement, e01s20 acceptance.
- Fork contract mirrored by fake-host cases: apps/host/api.contract.test.ts:3483 (observe never resizes; read_only answers), the pty-ack credit rules and 4008 close in packages/protocol/socket-frames.ts, and server-core.ts:155 (no watch on hc).
- Test gaps: no fork test covers an SDK-level observer with flow-control credit, and none covers geometry adoption on a herdr-core host (X6). Both are covered here against the fake host and checked live read-only.

## 7. Design

- Ordering is the safety: nothing is attached until role-ack confirms observe. A test fails if `attach` precedes role-ack on any connection, including reconnects.
- Geometry: the attach carries a provisional grid (the roster's cols/rows when known, else 120×36). The view adopts `pane-geometry` and never asks for its own size; the server ignores observer geometry for the pty.
- Flow control: the companion parses every byte so the VT state is exact, acks the cumulative offset after parsing, and sends at most 30 grid updates per second with latest-wins. Under game backpressure it drops intermediate grids, never bytes.
- No input path exists: the terminal view has no key handler, observe.ts exposes no send, and a boundary test asserts it imports no terminal send/keys/resize/interrupt APIs and emits no `input`, `keys` or `resize` frames.
- Legibility: at the guest stool (1.20 m eye, 0.65 m from the monitor) a 120-column grid gives about 0.5 cm cell width. The view uses MSDF text with a minimum 22 px cell height in the SubViewport and a pixel-snapped baseline.

Reason for Depth:
- Parsing in the companion, not in Godot: reuses Ovis' own Ghostty wasm engine, keeps VT complexity out of GDScript, and lets acks follow the real parse. The game only draws cells.

## 8. Interfaces and data

- IPC `desk.terminal.grid {agent_key, cols, rows, cells[], cursor, seq}` and `desk.terminal.rows {agent_key, seq, rows: {index, cells[]}[]}`
- `tools/legibility.sh <fixture-set>` prints accuracy per fixture and exits 1 below the threshold

## 9. Quality bar

- OCR character accuracy ≥ 99% on the fixture set at the guest-stool shot, High preset, night and day.
- Agent legibility inspection at the guest stool on the desktop monitor.

## 10. Performance budget

- Fake-host latency p95 < 100 ms from byte to presented frame at 30 Hz updates.
- Companion CPU < 5% of one core for a 2 MB/s burst (measured).

## 11. Comfort, accessibility and privacy

- Terminal content stays in memory, is never logged or written, and isn't captured by live screenshots (review shots use fixtures).

## 12. Failure modes

- No role-ack within 3 s: no attach is sent; the monitor shows 'Terminal view unavailable' and the desk stays status-only.
- `read_only` error or any sign the connection isn't an observer: detach, close the channel, show 'Terminal view unavailable'.
- 4008 slow-consumer close: one explicit reopen (role → role-ack → attach) after 1 s; a second 4008 within 60 s leaves the view off with 'Terminal too busy to show'. Reopening only reads, so it isn't an action retry.
- pty-exit or pane-exited: 'Terminal closed', desk returns to status-only.
- Reconnect: re-send role, wait for role-ack, re-attach, and redraw from the replay.

## 13. Cross-platform

- ghostty-vt.wasm runs on any Bun target. The font and SubViewport rendering are portable.

## 14. Test strategy

Automated evidence:
- bun test --cwd companion test/terminal
- bun test --cwd companion test/ovis/observe.test.ts
- tools/godot-test.sh game/tests/terminal
- tools/legibility.sh fixtures/agents
- tools/latency-trace.sh

Manual acceptance:
- verify-script: agent legibility inspection of the guest-stool close-ups (night and day) plus the OCR report, written to review/approvals/e01s15-legibility.yaml with evidence_kind agent-inspection.
- verify-script: the implementing agent runs a 10-minute read-only observe of one pane via the configured Ovis, comparing the pane's cols/rows from the roster before and after and confirming no `read_only` errors, written to review/approvals/e01s15-live-view.yaml with evidence_kind local-live-test. Without a configured Ovis the record says so.

## 15. Steps

1. Observe module: role-ack gate, attach with flow control, geometry adoption, ack after parse, detach, reconnect and 4008 reopen, against the fake host → verify: `bun test --cwd companion test/ovis/observe.test.ts`
2. Ghostty parse, dirty rows and latest-wins coalescing → verify: `bun test --cwd companion test/terminal`
3. Godot terminal view on monitor_surface → verify: `tools/godot-test.sh game/tests/terminal`
4. Focus lifecycle including blur, pane change and close → verify: `tools/integration.sh terminal-focus`
5. OCR legibility suite → verify: `tools/legibility.sh fixtures/agents`
6. Latency trace on the fake host → verify: `tools/latency-trace.sh`
7. Agent legibility inspection and live read-only view records → verify: `tools/review-check.sh review/approvals/e01s15-live-view.yaml`

## 16. Out of scope

- Typing into the terminal, resizing, interact attach or claiming control (never in World).
- Using the `watch` frame (optional later on pty-cli hosts only).
- Scrollback browsing (later).

## 17. Acceptance criteria

- **AC1.** On every connection, including reconnects, `attach` is sent only after `role-ack {mode:'observe'}`; the fake host log proves it.
- **AC2.** The fake host log for the whole terminal suite contains no `input`, `keys`, `resize`, interact attach, `keep_size` or `watch` frames from World.
- **AC3.** Against the hc-style fake host (no `watch` feature) focusing a desk shows the live terminal.
- **AC4.** The view adopts `pane-geometry`; with a provisional 120×36 attach and a 200×50 pane, the grid shown is 200×50 and the pane size never changes.
- **AC5.** `pty-ack` offsets are sent only after the bytes are parsed, never on receipt or after a reconnect replay alone.
- **AC6.** Leaving focus, blur or switching desks sends `detach` within 1 s.
- **AC7.** Under a 2 MB/s burst the game receives ≤ 30 updates/s and the final screen equals the fixture's final screen.
- **AC8.** A 4008 close leads to exactly one reopen; a second 4008 within 60 s leaves the view off with its message.
- **AC9.** OCR accuracy ≥ 99% on the fixture set at the guest-stool shot at High, night and day.
- **AC10.** Fake-host byte-to-frame latency p95 < 100 ms.
- **AC11.** A runtime move or session switch detaches the old pane, attaches the new one and shows 'Session changed' until data arrives.
- **AC12.** Both agent records pass `tools/review-check.sh`, honestly labelled.

## 18. Verification Script (Step-by-Step)

1. Run `tools/check.sh terminal` (all automated steps).
2. verify-script: the implementing agent inspects the full-resolution evidence against the story checklist and writes the record (reviewer: agent id and model, reviewer_kind: agent, evidence_kind: agent-inspection) for the guest-stool close-ups and OCR report in review/approvals/e01s15-legibility.yaml.
3. verify-script: observe one live pane read-only for 10 minutes through the configured Ovis, compare cols/rows before and after, and write review/approvals/e01s15-live-view.yaml with evidence_kind local-live-test.
4. Run `tools/review-check.sh review/approvals/e01s15-legibility.yaml` and `tools/review-check.sh review/approvals/e01s15-live-view.yaml`.

## 19. Risks

- P0: an ordering bug attaches before the role is observe and claims control. Mitigation: role-ack gate, frame-log assertions, and the host's own rule that only interact attaches without keep_size may claim control.
- P1: the raw-frame path drifts from the host. Mitigation: pinned protocol types, fake-host cases mirroring api.contract.test.ts:3483, X2 asks for an SDK helper.
- P2: ack credit mistakes stall the stream (4008). Mitigation: offset tests and the single reopen rule.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: observe-only attach; World never types into, resizes or claims any terminal; no `watch` dependency; no scrollback browsing in e01
