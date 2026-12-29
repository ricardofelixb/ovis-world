# e01s12 Show agent quota without a billing poller

```
STORY KEY: e01s12
TITLE:     Show agent quota without a billing poller
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: Quota is optional, unparsed agent text. Long values may be clipped. No provider totals, countdowns or account health.

### 1. Business narrative [draft]

The old palette asked a host about every provider account. hc agents can already publish model, context, effort and quota. These values describe an agent, not necessarily the player’s entire subscription.

### 2. Value statement [draft]

As a player, I want the available quota beside the right agent without granting World access to billing accounts.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

A roster snapshot or a labels event updates an agent. The player opens or keeps open the agent palette.

### 5. Main flow and business logic [draft]

1. Project hc agent labels through the roster fields added in e01s02. Keep the existing model and context display.
2. Show a short optional effort and quota in that agent’s palette detail line. Keep the workspace and status legible.
3. Use the entire list area for agents. No strip, request on open, refresh timer or provider lookup remains.
4. Apply a changed label map on the next world patch without changing the selection or creating a finish.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. A label is absent, removed, empty or unsafe. Omit it, never synthesize a percentage or reuse a previous reading.
6b. A row is narrow or a value is long. Fit the detail to the available width and leave the floor badge, name and focus intact.
6c. Two agents on the same provider have different quotas. Neither overwrites the other.

### 7. Interface elements [draft]

Existing agent palette. Remove the subscription strip, warnings and reserved space. Label the optional value as quota, not a plan total.

### 8. Domain model [draft]

Optional agent `effort` and `quota` strings; use `modelLabel` and `contextPercent` as before. Remove the provider plans and windows model.

### 9. Integrations and boundaries [draft]

- hc labels via the subscribed roster (perennial, direction: in).
- IPC v1 snapshot and patch (perennial, direction: in). No new messages.

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- No additional RPC per palette open, refresh or label change. Keep scrolling and selection stable across layout changes.

### 15. Security and compliance *NFR* [draft]

- Use bounded plain text for labels, never account names, credentials or raw metadata maps. No provider sign-in, token lookup or persisted quota.

### 16. UX and accessibility *NFR* [draft]

Keep keyboard search, navigation and row height. The palette remains useful without any labels.

### 17. Acceptance criteria [draft]

Scenario: Quota changes
  Given an open palette and an agent with model, context, effort and quota
  When  a label event changes only quota
  Then  the same row updates with no usage request, selection change or finish

Scenario: Label cleared (6a)
  Given an agent with a visible quota
  When  its next map contains no quota
  Then  the old value disappears and the row still works

Scenario: Narrow palette (6b)
  Given a long quota string on a narrow viewport
  When  the user searches and moves down
  Then  the badge and selection remain visible without overflow

Scenario: Two agents (6c)
  Given two agents with distinct quota labels
  When  both appear together
  Then  their readings remain separate

Scenario: No billing frames
  Given the updated schema
  When  a usage.read or usage.report arrives
  Then  neither frame is valid and no provider handler runs

### 18. Out of scope [draft]

- Computing usage, polling providers or deriving quota from a transcript.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md

## Requirements

#### MODIFIED: Agent information
**Before:** The palette reserves space for aggregate subscription windows.
**After:** A row can show that agent’s own hc effort and quota labels without reserving a strip.

#### REMOVED: Provider usage reads
**Before:** `usage.read` triggers a provider lookup and `usage.report` feeds the strip.
**After:** (removed) The subscribed roster already carries any quota the agent supplies.

## Design

- `companion/src/hc/roster.ts` and `companion/src/model/index.ts`: use the optional fields from e01s02. Treat `labels` as a replacement. Limit effort and quota to short, single-line display text using the existing sanitizers. Clear them on removal, offline or identity change. No percentage parser for quota.
- `game/core/interaction/agent_palette.gd`: remove `UsageStrip`, its layout calculations and the strip reservation. Pass optional values through `_row` into `_draw_agent`; use `FloorPicker.fit_name` on the detail line. Remove `usage.gd`, `usage_strip.gd`, setup and `usage.refresh()` in `desktop.gd`.
- Delete `companion/src/ipc/usage.ts` and `companion/src/ovis/usage.ts`. Remove the usage callback between preview and pulls in `ipc/server.ts`, `main.ts` and test call sites in the same change. Remove both frames and unused usage definitions from `contracts/ipc/v1/{message.schema.json,golden.json,README.md}`. Keep the existing agent patch, not a replacement usage event.

## Dependents and test gaps

- Replace `game/tests/interaction/test_usage.gd` with quota, missing-label and narrow-layout cases in `test_agent_palette.gd`. Remove the `usage.read` exception in `game/tests/interaction/speech-interrupt.gd` so an unexpected request fails.
- Replace `companion/test/ipc/usage.test.ts` and the usage-specific golden assertions in `schemas.test.ts` with rejection and dispatcher-order checks. `server.test.ts` must exercise `prs.watch`, voice and file after the signature change.
- Existing `companion/test/model` cases cover context and model but not quota removal or cross-agent leakage. Add roster and patch tests.

## Steps

1. Verify replacement labels, clipping and quota isolation through world patches → verify: `bun test --cwd companion test/hc/roster.test.ts test/model`
2. Replace the palette strip and remove game-side polling → verify: `tools/godot-test.sh game/tests/interaction && tools/integration.sh speech-interrupt`
3. Delete usage frames and readers; verify downstream dispatcher order → verify: `bun test --cwd companion test/ipc/schemas.test.ts test/ipc/server.test.ts test/hc/pulls.test.ts`
4. Check the companion and game after removal → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6 && tools/godot-test.sh game/tests/presentation`

## Verification Script (Step-by-Step)

1. Open the palette with two differently labelled fixtures. Check both readings.
2. Change one label, then clear it. The second row never changes.
3. Search and navigate with the keyboard on a narrow viewport. Check the fake’s call log for no billing requests.
