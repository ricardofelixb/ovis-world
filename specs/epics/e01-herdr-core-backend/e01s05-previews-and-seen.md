# e01s05 Desk previews, finish notices and seen state

```
STORY KEY: e01s05
TITLE:     Desk previews, finish notices and seen state
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: The preview is a cut from the visible screen, so some interface text can show in it, and an answer longer than the screen starts in the middle. It doesn't refresh while a turn runs unless the status changes. Seen state lasts until World closes and isn't written to `herdr.seen`.

### 1. Business narrative [draft]

A player reads the room from a distance: what each agent last said, and who just finished. Today that comes from transcripts that only Ovis can read.

hc knows each agent's status and can read its screen. That is enough for a short preview.

### 2. Value statement [draft]

As a player, I want each monitor to show the agent's latest words, so that I know who needs me without sitting down.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The game sends `desk.preview.read` for a lead, as it does today when a lead's status, turn or snippet changes.

### 5. Main flow and business logic [draft]

1. The companion calls `terminal.read {lines: 0}` for that agent.
2. A pure function cuts the agent's last answer from the screen text.
3. It drops any line that looks like a credential and keeps up to 520 characters.
4. For an agent at rest, it replies with that text. `final` is true when the agent is `done`.
5. For a working agent, it replies with an empty text and `work`, whose step is the status title or message.
6. When the player looks at a finished desk, `seen.share` marks that turn as seen in the companion.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. The cut finds nothing. The reply uses `status.msg`, or an empty text.
6b. The agent left or its machine dropped before the read ended. The reply has an empty text.
6c. Someone already saw the turn in Herdr, so `herdr.seen` covers it. The desk is idle.
6d. The agent starts a new turn after it was seen. The next finish shows again.

### 7. Interface elements [draft]

Context: existing.
Static elements: desk monitor, finish notice.
Dynamic elements: preview text, step line.

### 8. Domain model [draft]

Not applicable. No entity changes.

### 9. Integrations and boundaries [draft]

- herdr-core `terminal.read` (perennial, direction: in).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- One read per request and no polling. The game already sends at most four a second.
- A reply within 1 s on a local core.

### 15. Security and compliance *NFR* [draft]

- Lines that match a known token prefix, a PEM header or a URL with a password are dropped before the text leaves the companion.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Finished answer
  Given an agent that is done with an answer on screen
  When  the game asks for its preview
  Then  the reply has that answer and `final: true`

Scenario: Working agent
  Given an agent that works with a status title
  When  the game asks for its preview
  Then  `work.steps` has the title and the text is empty

Scenario: Nothing to cut (6a)
  Given a screen with only a prompt box and a status message
  When  the game asks
  Then  the text is the status message

Scenario: Agent left (6b)
  Given a preview in flight
  When  the terminal finishes
  Then  the reply has an empty text

Scenario: Seen in Herdr (6c)
  Given a done agent whose `herdr.seen` equals its turn
  When  the roster updates
  Then  the desk is idle and no notice shows

Scenario: Seen here (6d)
  Given a done agent
  When  the player looks at it, then it finishes another turn
  Then  the first finish clears and the second one shows

Scenario: Credential on screen
  Given a screen line with a GitHub token
  When  the game asks
  Then  no part of that line is in the reply

### 18. Out of scope [draft]

- Speaking the answer, which e01s08 adds.
- Writing `herdr.seen`.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md
- https://github.com/herdrdev/herdr-app/blob/master/docs/labels.md

## Requirements

#### MODIFIED: Preview source
**Before:** The companion reads and verifies the agent's transcript through Ovis, with parsers per harness.
**After:** For an hc agent it cuts the last answer from the visible screen, else uses `status.msg`.

#### MODIFIED: Seen state
**Before:** Seen finishes sync through the Ovis `/api/seen` route.
**After:** For an hc agent, World reads `herdr.seen` and keeps its own marks in memory.

## Design

- `companion/src/hc/screen-text.ts`: `lastAnswer(screen, prompt?)`, about 30 lines and with no rule per harness.
  1. Cut the input box: everything from the last horizontal rule or box edge down, or from the rule above it when two frame the input.
  2. With `prompt`, start after the last line that holds its first words. If it isn't there, return nothing.
  3. Walk up from the end. A line that starts with `•`, `●` or `⏺` belongs to the answer without its mark and ends the walk. A line that starts with another tool or prompt mark (`>`, `›`, `❯`, `○`, `▸`, `✓`, `⎿`) or a rule ends it and is left out.
  4. Join wrapped lines into paragraphs.
- Tests use screens in `companion/test/hc/screens/` for pi, Antigravity, Claude Code and Codex, written by hand with invented text. Never commit a capture of a real session.
- `companion/src/hc/preview.ts`: answers `desk.preview.read` with the frame the contract has today. `conversation` is a hash of the `terminalId`.
- `seen.share` publishes the reducer's existing `seen` event with that finish. No new store. Use the machine, terminal instance and turn for local marks. A `status` change can precede its `turn` event. Decide a new finish on `turn`, not twice. A missing `herdr.seen` means use local state, not turn zero. Never call a seen endpoint or write a label.
- The companion sends no `desk.preview.changed` for hc agents, because the roster patch already makes the game ask again.

## Dependents and test gaps

- `game/core/presentation/desk_binder.gd` reads `text`, `work`, `final` and `conversation`, and needs no change. `game/tests/presentation/run.gd` covers it through `tools/integration.sh desk-binding`.
- `game/core/interaction/lead_notice.gd` waits for a `final` preview before a finish notice. `game/tests/notifications` covers it.
- `companion/test/desk/run.ts` drives that integration with the fake Ovis host. Move it to fake hc. Cover status then turn, missing seen, label replacement and an old finish at the same bare address on a different machine. Verify that screen and status fallback use the same redaction.

## Steps

1. Cut the last answer from a screen, with table tests per harness screen → verify: `bun test --cwd companion test/hc/screen-text.test.ts`
2. Answer preview reads and keep credentials out → verify: `bun test --cwd companion test/hc/preview.test.ts`
3. Mark a finish seen locally and honour herdr.seen → verify: `bun test --cwd companion test/hc/roster.test.ts`
4. Bind previews, finishes and seen marks in the real game against fake hc → verify: `tools/integration.sh desk-binding && tools/godot-test.sh game/tests/notifications`
5. Read a real screen → verify: `tools/hc-live.sh preview`
6. Keep the whole companion green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6`

## Verification Script (Step-by-Step)

1. Let an agent finish a turn while you walk around.
2. A notice shows its last answer, and its monitor shows the same text.
3. Look at the desk. The finish light goes out.
4. Finish a turn, look at it in Herdr, and check that World shows it as idle.
