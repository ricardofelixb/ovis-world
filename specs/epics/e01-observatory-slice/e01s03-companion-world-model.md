# e01s03: Companion world model: identity, attention, helpers, reconnects and moves

## 1. Identity

- Story: e01s03 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P0 · BCPs: 7 · Depends on: e01s02
- Tasks ledger: `e01s03-tasks.yaml` · Story verify: `bun test --cwd companion test/model`

## 2. User story

As Ricardo walking into Meridian, I want every desk, mascot and board row to reflect exactly what Ovis knows about my machines, agents and helpers, including who needs me, and to stay correct through reconnects, runtime moves and session switches, so the room never lies.

## 3. Context

- Identity rules: docs/sdk-sessions.md:25,59–83 and packages/sdk/sessions.ts:16 (LiveSession.target null when the conversation is unconfirmed, with `targetRefusal {code,message}` since a422cfa0d). A pane ID means its current occupant. docs/runtime-move.md: a runtime move reopens agents in new panes.
- Attention: packages/protocol/attention.ts knownStatus(), rollupStatus() and shownStatusOfWord() with SEEN_LABEL 'herdr.seen', shared by web, TUI and hc. World reuses them through the pinned protocol rather than re-deriving them.
- Helpers: packages/protocol/protocol.ts:82 parent_pane_id. Species/mood: apps/web/src/fork/office/Pet.tsx:29 speciesOf and :39 moodOf, piPets.tsx PROVIDER_PETS (web app code, not importable).

## 4. Scope delta (ADDED)

- companion/src/model/: WorldModel, AgentRecord, MachineRecord, keying, attention, species, helpers, freshness, and a reducer from Ovis events to model patches
- companion/src/model/species.ts: a small mapping table with a header citing the fork files and the commit it mirrors, plus parity test cases
- Golden model snapshots per scenario under contracts/scenarios/golden/

## 5. Dependencies and packages

- [OK] @ovis/protocol attention.ts and seen.ts through the pinned vendor tree
- [OK] @ovis/sdk sessions/events through companion/src/ovis

## 6. Impact: dependents and test gaps

- Dependents: e01s04 serialises this model over IPC, and e01s14/e01s15/e01s18 read keys, targets and capabilities from it.
- Fork behaviour mirrored: Pet.tsx speciesOf/moodOf and piPets PROVIDER_PETS (Pi panes choose species by provider from conversation metadata).
- Test gaps covered here: reconnect re-snapshot, runtime move to a new pane, a session switch inside a pane, unconfirmed identity, helper attach/detach, a machine going offline.

## 7. Design

- Agent key: `conv:<machineId>:<conversation id>` when target is confirmed, else `term:<machineId>:<paneId>` with label 'Terminal' and capabilities.send=false plus the host's targetRefusal message.
- Runtime move: the same conversation in a new pane keeps the same key, updates paneId/terminalId and invalidates the binding until the next roster row confirms it.
- Session switch inside a pane: a new conversation gets a new key and the old key's record becomes `away` (kept for 5 minutes for continuity, never addressable).
- Reconnect: on a socket drop every record becomes `stale` (shown dimmed in-world). On reconnect the model rebuilds from a fresh snapshot, and bindings are never carried across.
- Attention per agent = shownStatusOfWord(...) via the pinned protocol. Machine/workspace roll-ups use rollupStatus. `needsYou` = blocked, or an unanswered prompt card.
- Capabilities per agent: send (confirmed target, no refusal, drive role), view (observe-role attach after role-ack; never requires the `watch` feature), speak (speech reachable), dictate (voice configured), seen (best-effort).
- The model is a versioned value with `rev`, and patches are JSON-Patch-like ops keyed by agent key, so the game can apply them in order and detect gaps.

Reason for Depth:
- The reducer is pure (events in, model out), so scenarios replay without sockets and golden snapshots catch regressions.

## 8. Interfaces and data

- `reduce(model: WorldModel, ev: OvisEvent): {model, patch}`
- `AgentRecord {key, keyKind, machineId, paneId, terminalId, label, agentKind, species, mood, attention, needsYou, finish, parentKey, helpers, capabilities, freshness, refusal}`

## 9. Quality bar

- No status is invented: unknown words map to `unknown`, which the room shows as still.

## 10. Performance budget

- Reducing 1,000 events takes under 20 ms on the dev machine (bench test, reported).

## 11. Comfort, accessibility and privacy

- The model holds labels and status words, never terminal contents or transcripts.

## 12. Failure modes

- Out-of-order events: rev gaps force a fresh snapshot.
- Unknown species/provider: falls back to sheep, as the fork does.

## 13. Cross-platform

- Pure TypeScript with no OS APIs.

## 14. Test strategy

Automated evidence:
- bun test --cwd companion test/model
- Golden snapshot comparison for all scenarios

Manual acceptance:
- none

## 15. Steps

1. Define the model types and pure reducer with keying rules → verify: `bun test --cwd companion test/model/keying.test.ts`
2. Attention through the pinned attention.ts and seen.ts → verify: `bun test --cwd companion test/model/attention.test.ts`
3. Species and mood mapping with fork-parity cases → verify: `bun test --cwd companion test/model/species.test.ts`
4. Helpers via parent_pane_id and machine roll-ups → verify: `bun test --cwd companion test/model/helpers.test.ts`
5. Reconnect, runtime move and session switch through scenario replay → verify: `bun test --cwd companion test/model/lifecycle.test.ts`
6. Golden snapshots for every scenario → verify: `bun test --cwd companion test/model/golden.test.ts`

## 16. Out of scope

- Desk assignment and visuals (e01s14).
- Prompt answering (roadmap e02).

## 17. Acceptance criteria

- **AC1.** A row with target null yields a `term:` key labelled Terminal, with send disabled and the host's refusal message kept.
- **AC2.** In runtime-move.yaml the agent keeps its key while paneId changes, and its binding is invalid until reconfirmed.
- **AC3.** In session-switch.yaml a new conversation in the same pane gets a new key, and the old key is `away` and never addressable.
- **AC4.** In reconnect.yaml all records go stale on the drop and rebuild from a fresh snapshot, with no binding carried over.
- **AC5.** Attention words match attention.ts for every scenario row, including done-versus-idle by the seen label.
- **AC6.** Species/mood parity cases pass for hermes, claude, codex, opencode, antigravity/agy and pi (by provider), with sheep as the fallback.
- **AC7.** Golden snapshots are stable across two runs.

## 18. Verification Script (Step-by-Step)

1. Run `bun test --cwd companion test/model` and confirm all pass.
2. Open contracts/scenarios/golden/night-shift.json and confirm one blocked, one working and one done-unseen agent.

## 19. Risks

- P0: an identity rule misread makes a send address the wrong occupant. Mitigation: sends never use this model's binding without the host's recheck (e01s18), and the lifecycle tests cover each rule.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: species mapping is a small table mirrored from the fork's web app (cross-repo X8 proposes moving it into @ovis/protocol)
