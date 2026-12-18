# e01s20: Desktop slice acceptance: live mirroring, reconnects, privacy, lifecycle and the review package

## 1. Identity

- Story: e01s20 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P0 · BCPs: 6 · Depends on: e01s07, e01s14, e01s15, e01s16, e01s17, e01s18, e01s19
- Tasks ledger: `e01s20-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s20-slice.yaml`

## 2. User story

As Ricardo, I want honest proof that the whole slice is beautiful, fast, safe and correct on my Omarchy desktop, with live sessions mirrored both ways and agents left working when the game closes, delivered without waiting on me.

## 3. Context

- The slice: one exquisite desk, an animated agent reflecting real Ovis activity, a legible focused live terminal and a first voice exchange, on desktop. VR is archived (e01s21).
- Gray box never counts. Automated evidence and manual acceptance are reported separately.

## 4. Scope delta (ADDED)

- tools/integration.sh acceptance: every scenario end to end on the Meridian world (night-shift, reconnect, runtime-move, session-switch, unconfirmed-identity, send-errors, prompt-card) with frame-log assertions (no interact attach, resize, keys, input or untargeted send; every attach after role-ack)
- Privacy audit: the fake host injects a canary string into terminal bytes, transcripts and replies; after a full session the audit scans user://, logs, the companion's temp dir and review/out for the canary and fails if found
- Soak: 30 minutes on night-shift with churn; companion RSS and game memory growth < 10%, no frame-time drift
- Perf binding: Meridian bench at High 2560x1440 and 3840x2160 with the full slice running; p99 ≤ 16.7 ms hard gate, p95 ≤ 8.33 ms goal recorded with the gap if missed
- review/approvals/e01s20-slice.yaml (agent-written) referencing the approved art (night, day, dusk, rain, close-ups), motion, audio, legibility and experience records plus the live acceptance checklist

## 5. Dependencies and packages

- [OK] no new packages

## 6. Impact: dependents and test gaps

- Dependents: roadmap e02–e05 start only after this acceptance.
- Covers the remaining test gaps: two-way mirroring, reconnect during focus and speech, runtime move during focus, privacy across all channels, closing mid-exchange.

## 7. Design

- Live acceptance is agent-run: read-only observation of the configured Ovis first (30 minutes), then the exchange with the scratch session from e01s18. Ricardo's working sessions are only observed.
- Mirroring both ways: a message sent to the scratch session through the Ovis SDK outside World appears on the World terminal and board; World's send appears in the roster seen by another client.
- Close mid-exchange: quitting while speech plays and a card is open drops both, detaches, and the agent keeps working (roster check).
- Ricardo's own 11 PM session is welcome after delivery and is recorded separately if he does it; it isn't a gate.

Reason for Depth:
- No new abstractions; this story only composes existing checks into acceptance.

## 8. Interfaces and data

- `tools/integration.sh acceptance`
- `tools/privacy-audit.sh`
- `tools/soak.sh 30m`

## 9. Quality bar

- All art, motion, audio, legibility and experience records approved at the final commit's hashes.

## 10. Performance budget

- High 2560x1440: p99 ≤ 16.7 ms required, p95 ≤ 8.33 ms goal reported. 3840x2160 recorded.

## 11. Comfort, accessibility and privacy

- Privacy audit passes with zero canary hits.

## 12. Failure modes

- A goal missed: recorded with its gap and the preset that meets it. The hard gate failing blocks acceptance.

## 13. Cross-platform

- tools/portability-check.sh passes at the acceptance commit.

## 14. Test strategy

Automated evidence:
- tools/integration.sh acceptance
- tools/privacy-audit.sh
- tools/soak.sh 30m
- tools/perf.sh --world meridian --preset high --res 2560x1440 --path all
- tools/portability-check.sh

Manual acceptance:
- verify-script: agent-run 11 PM session on Omarchy (world clock at 23:00, plus a real-night run if the session happens after 22:00): arrive, find the agent that needs attention, sit, read, speak, confirm, hear the reply, interrupt it, mirror an outside send, drop the network for 20 s, close the game and confirm through the roster that agents keep working. Recorded with every referenced inspection record in review/approvals/e01s20-slice.yaml (kind experience, evidence_kind local-live-test plus agent-inspection).

## 15. Steps

1. End-to-end scenarios on Meridian with frame-log assertions → verify: `tools/integration.sh acceptance`
2. Privacy canary audit → verify: `tools/privacy-audit.sh`
3. 30-minute soak → verify: `tools/soak.sh 30m`
4. Perf binding on Meridian → verify: `tools/perf.sh --world meridian --preset high --res 2560x1440 --path all`
5. Portability at the acceptance commit → verify: `tools/portability-check.sh`
6. 11 PM live session and the slice acceptance record → verify: `tools/review-check.sh review/approvals/e01s20-slice.yaml`

## 16. Out of scope

- VR acceptance (archived e01s21).
- Windows/macOS hardware runs (roadmap e05).

## 17. Acceptance criteria

- **AC1.** Every scenario passes on Meridian, and the frame log over the whole run has no interact attach, resize, keys, interrupt, input or untargeted send, and every attach follows role-ack.
- **AC2.** The privacy audit finds zero canary hits.
- **AC3.** The soak shows < 10% memory growth and no frame-time drift.
- **AC4.** High 2560x1440 p99 ≤ 16.7 ms on the RTX 4090 / i9-14900KF, and the p95 against 8.33 ms is recorded.
- **AC5.** Portability checks pass at the acceptance commit.
- **AC6.** The agent-written slice record exists after the agent-run 11 PM session and references approved art, motion, audio, legibility and experience records whose hashes match.
- **AC7.** Closing the game mid-exchange leaves the agent working (confirmed in the roster and in the fake-host log).
- **AC8.** No record in the slice package names Ricardo as reviewer; every record states its evidence_kind.

## 18. Verification Script (Step-by-Step)

1. Run the five automated commands above and keep their outputs in review/out/acceptance/.
2. verify-script: perform the 11 PM session checklist as the implementing agent and write review/approvals/e01s20-slice.yaml.
3. Run `tools/review-check.sh review/approvals/e01s20-slice.yaml`.

## 19. Risks

- The 120 FPS goal at 2560x1440 is missed with full Forward+ effects. Mitigation: presets; the hard gate is 60 FPS p99, the goal gap is reported in the slice record.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: desktop on Omarchy only; VR acceptance is archived with e01s21 and Windows/macOS runs come in e05
