# e01s04 Sit down and type

```
STORY KEY: e01s04
TITLE:     Sit down and type
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: The PTY is shared. A seated resize can reflow other views. Standing leaves the last applied size until another viewer sets its own. XR has no panel grid and uses the observed size. Programs that ask for win32-input-mode get normal VT keys.

### 1. Business narrative [draft]

Watching is half the job. A player sits down to answer a question, approve a command or wake a sleeping chat.

A terminal that fits the desk panel should fill the screen when the player presses F11. Only an active seat gets to change its size. Herdr or Alma can take it back on focus.

### 2. Value statement [draft]

As a player, I want to type into an agent's terminal from its desk, so that I can answer it without leaving World.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The player is at an hc agent's desk and sits down, which sends `terminal.begin`.

### 5. Main flow and business logic [draft]

1. The game sends `terminal.begin` with the active panel or fullscreen grid. The companion closes the observer.
2. `terminal.attach {terminal, observe: false, cols, rows}` uses that grid immediately. This is a fresh active attach, not a resumed one.
3. Apply the grid to Ghostty before the first paint. Send `terminal.state` with a fresh input ID and omit `fixed` on active grids.
4. Keys and wheel input use DATA in the program's current modes. F11, Esc, window and font changes send `terminal.resize` when the target changes. Send RESIZE on the same channel.
5. On `terminal.end` revoke input, discard pending sizes and CLOSE. If still watching, reattach with `observe: true, resize_notifications: true` and `fixed: true` as in e01s03. Never restore a saved size.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. Alma or Herdr reclaims focus and sets its size. World does not reattach or echo the `size` event back as RESIZE. A passive observer follows incoming grid changes.
6b. The agent is a sleeping Alma pane. Enter wakes it, as it does in any terminal.
6c. The stream ends. The game gets `terminal.state` with `ready: false, input_id: ""` and drops its grant.
6d. A key arrives with an old input ID. It is dropped.
6e. The player stands up while attach is pending. Close a late channel without granting input, painting or sending a queued RESIZE.
6f. XR requests input with no 2D panel. Its `terminal.begin` has no grid. Use the observed dimensions and never invent a resize.

### 7. Interface elements [draft]

Context: existing.
Static elements: seated panel, fullscreen view.
Dynamic elements: input ready state.

### 8. Domain model [draft]

Not applicable. No entity changes.

### 9. Integrations and boundaries [draft]

- herdr-core `terminal.attach` stream (perennial, direction: both).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- Keep the game's 100 ms resize debounce and suppress duplicate sizes. Keep only the latest changed target during attach.

### 15. Security and compliance *NFR* [draft]

- Input needs a seated desk and its current input ID, as today.
- DATA is for human input. The existing renderer generates no terminal replies to forward. Never synthesize answers, inspect input bytes to distinguish them or send AUTOMATIC_INPUT from an observer.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Type
  Given a seated player
  When  they type hello and press Enter
  Then  the program receives hello and a carriage return once

Scenario: Panel, fullscreen and back
  Given a passive desk at 200x120
  When  the player sits at 100x30, expands to 160x50, returns to 100x30 and stands
  Then  active attach requests 100x30, exactly two RESIZE frames follow on that channel, and standing sends no restore

Scenario: Resize elsewhere (6a)
  Given a desk World just released
  When  another client makes the terminal 90x25
  Then  the observing desk follows at 90x25 without sending input or a resize

Scenario: Wake a sleeping chat (6b)
  Given a desk that runs alma-rest.sh
  When  the player presses Enter
  Then  the line reaches the script and its shell starts

Scenario: Stream ends (6c)
  Given a seated player
  When  the program exits
  Then  input stops and the desk says Terminal closed

Scenario: Old key (6d)
  Given a player who stood up and sat down again
  When  a key with the earlier input ID arrives
  Then  nothing is written

Scenario: End during attach (6e)
  Given an outstanding active attach and a pending fullscreen resize
  When  the seat ends before hc replies
  Then  the late stream is closed, no grant is issued and no RESIZE is written

Scenario: XR grant (6f)
  Given a reader with no panel
  When  it requests a grant
  Then  it can type at the observed size without waiting for a resize message

### 18. Out of scope [draft]

- Dictation and image paste, which e01s07 adds.
- Unreleased size control, size negotiation, ownership tracking and restoring a prior grid.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/v0.1.23/schema/README.md
- contracts/ipc/v1/README.md

## Requirements

#### MODIFIED: Seated input
**Before:** Ovis grants an interact role, sends a receipt per key and can resize the pane.
**After:** A fresh active attach sets the seated grid. DATA carries human input without receipts. Only a changed seat target writes RESIZE.

## Design

- `game/core/terminal/desk_input.gd`: include `_active_target_grid()` in `terminal.begin` when nonzero. Keep the existing immediate `terminal.resize` and later debounced changes. The matching initial resize is a no-op on hc. The pair avoids a timer or waiting forever for XR to send a separate resize.
- IPC v1: add optional paired `cols` and `rows` to `terminal.begin` in the schema, goldens and README. Validate both or neither with the `terminal.resize` bounds in `companion/src/ipc/server.ts`. Carry them via `terminal/input.ts` and `terminal/focus.ts` to `begin`. Do not change the grant, key or end frames.
- `companion/src/main.ts`: enable `drive` for connected hc machines. Route hc terminal actions to `focusedTerminal.action` directly until e01s07 brings those actions under the card. The current `(card ?? sample)` dispatch cannot deliver seat input without a card. Keep Talk and dictation disabled here.
- `companion/src/hc/terminal.ts`: one 0.1.23 attach path, no `size_control` feature check or fallback. Switch only on begin/end or loss. Guard the channel with the current seat identity. `resize` ignores observers, duplicates and revoked seats. Queue only the latest target during active attach. On success apply initial geometry before DATA, then flush a changed size. On disconnect revoke the seat and require a new gesture.
- hc 0.1.23 RESIZE is kind 3 with `u16 LE cols, u16 LE rows`. Call `screen.geometry(cols, rows, false, true)` on active size changes without waiting for an observer repaint. A size event is not a request to send a resize. No negotiation, release-size RPC or restore.
- `insert(input_id, text)` writes one line without Enter. It refuses text that `insertTextProblem` refuses and a blocked agent.
- `companion/src/terminal/encode.ts`: move `insertTextProblem` here from the vendored protocol package.
- `tools/hc-live.sh type`: on the isolated core inspect `terminal.get` after attach and both resizes, type into a fixture, end, then have a second viewer resize. Assert the new size holds and the watching desk follows it.

## Dependents and test gaps

- `companion/test/terminal/focus.ts` must now exercise the compiled companion's IPC path, including begin, resize, key, end and a return to passive viewing. A stream unit test alone misses dispatch and grant errors.
- `companion/src/terminal/encode.ts` keeps its key tables. `companion/test/terminal/encode.test.ts` covers them.
- `desktop.gd` opens the panel before begin. `seated_panel.gd`, `fullscreen.gd` and `terminal_view.gd` depend on the fixed flag and pending-grant hold. Extend `game/tests/cards/test_desk.gd` and `game/tests/interaction/rooms.gd` for the initial pair. Preserve the no-grid request in `game/tests/xr/reading/test_reader.gd`.
- `companion/test/terminal/input.test.ts` covers Ovis receipts only. Add frame-level tests in `companion/test/hc/terminal.test.ts` for the actual grid, little-endian bytes, delayed attach, end/loss, an external viewer, XR, stale input and no passive writes.

## Steps

1. Pass the panel grid on begin, preserving XR grants and validating both dimensions → verify: `bun test --cwd companion test/ipc/schemas.test.ts test/ipc/server.test.ts && tools/godot-test.sh game/tests/cards && tools/godot-test.sh game/tests/xr/reading`
2. Attach with observe: false at the seat grid, send DATA and changed RESIZE frames, then return to passive watching → verify: `bun test --cwd companion test/hc/terminal.test.ts`
3. Move insertTextProblem into encode.ts and add insert → verify: `bun test --cwd companion test/terminal/encode.test.ts test/hc/terminal.test.ts`
4. Sit, resize, type and stand through the compiled companion and exercise room controls → verify: `tools/integration.sh terminal-focus && tools/integration.sh rooms`
5. Check active panel size, fullscreen, release and another viewer on isolated hc → verify: `tools/hc-live.sh type`
6. Keep both sides green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6 && tools/godot-test.sh game/tests/cards && tools/godot-test.sh game/tests/terminal`

## Verification Script (Step-by-Step)

1. Open an agent in Herdr and sit at its desk in World.
2. Type a short prompt and press Enter. It appears in both.
3. Press F11, then Esc. The terminal fits each view. Stand up. Focus the terminal in Herdr and resize it. World follows without taking the size back.
4. Sit at a sleeping Alma chat and press Enter. Its shell starts.
