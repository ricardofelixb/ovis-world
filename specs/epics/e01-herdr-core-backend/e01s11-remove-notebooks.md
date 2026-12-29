# e01s11 Remove Ovis notebooks and their shortcuts

```
STORY KEY: e01s11
TITLE:     Remove Ovis notebooks and their shortcuts
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      S
```

Accepted limits: Existing notes stay wherever the Ovis host stored them. World provides no replacement editor or importer.

### 1. Business narrative [draft]

The notebooks in the lounge and beside the desks edit records on an Ovis fork. A book that opens onto an error is worse than no book. Retire the feature without touching stored notes.

### 2. Value statement [draft]

As a player, I want every remaining office interaction to work without a notebook server.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

World creates the office, restores saved shortcuts and opens a connection to the companion.

### 5. Main flow and business logic [draft]

1. Build each room without notebook stations, pointer targets or prompts.
2. Show only active bindings in settings. Route input to the remaining desk, laptop and board controls.
3. Reject `notes.list`, `notes.read`, `notes.create`, `notes.save` and `notes.result` in IPC v1. No handler calls the fork.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. Old settings include a notebook binding. Ignore it without resetting other settings.
6b. The terminal has keyboard focus. B and the former chord do not suspend it or open an overlay.
6c. A player picks up a PR card. The shared cover shader still loads.

### 7. Interface elements [draft]

Remove the notebook stations, editor, page actions, B and Ctrl+Shift+N entries. Keep the laptop, palette, voice, PR and terminal controls.

### 8. Domain model [draft]

Remove only the note and notebook frame definitions. There is no content migration or remote deletion.

### 9. Integrations and boundaries [draft]

- Godot ↔ companion IPC v1 (perennial, direction: both); the `/api/fork/notes` integration ends.

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- No dangling preloads or empty pointer targets in the office or alternate worlds. Large diff here is deletion of complete feature files, not new logic.

### 15. Security and compliance *NFR* [draft]

- No read, export, deletion or conversion of any existing notes.

### 16. UX and accessibility *NFR* [draft]

Tab order skips the former stations. The other key bindings remain visible and usable.

### 17. Acceptance criteria [draft]

Scenario: No notebooks
  Given a fresh office
  When  the player visits each former station
  Then  there is no book, activation hint or focus stop

Scenario: Old bindings (6a)
  Given settings with a saved all_notes binding
  When  the player opens the controls list
  Then  there is no notebook entry and the other saved keys work

Scenario: Seated input (6b)
  Given a player typing at a desk
  When  the old notebook shortcut is pressed
  Then  the terminal stays active and no notes frame is sent

Scenario: PR cover (6c)
  Given an available pull request
  When  the player picks it up
  Then  the card draws and returns normally

Scenario: Contract retirement
  Given valid examples of the five old frames
  When  the v1 validator checks them
  Then  all five are rejected while the remaining examples pass

### 18. Out of scope [draft]

- Reworking unrelated stationery, book-shaped props, sound effects shared with other cards or PR UI.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md

## Requirements

#### REMOVED: Office notebooks
**Before:** Stations and shortcuts open a notebook backed by `notes.*` and the fork’s notes service.
**After:** (removed) There is no notebook UI, IPC or backing call because hc has no such product feature.

## Design

- In `game/core/interaction/desktop.gd`, remove creation, `_stations`, registration, targeting, input capture, `terminal.suspend` hook and modal guards specific to notes. Remove `all_notes` and `notes_menu` from `game/core/settings/comfort.gd` and `graphics_card.gd`.
- Delete `game/core/interaction/notes.gd`, its `journal_*` editor, motion, pages and shaders and `game/core/presentation/notebook.gd`. Do not delete `game/core/presentation/journal.gdshader`: `pr_card.gd` still preloads it. Leave unrelated Godot sidecars alone.
- Remove `companion/src/ovis/extensions/notes.ts`, its construction and last callback in `companion/src/main.ts`, and the final argument, import and cases of `startIpc` in `companion/src/ipc/server.ts`. Other positional arguments stay put.
- Remove only note entries, definitions and examples in `contracts/ipc/v1/{message.schema.json,golden.json,README.md}`. No no-op handlers.

## Dependents and test gaps

- Retire `game/tests/notes` with the editor. Replace the notebook part of `game/tests/interaction/test_office_overview.gd` with assertions for the remaining laptop shortcuts, no notebook target and uninterrupted input. `game/tests/settings` needs an old-binding fixture.
- `companion/test/ipc/notes.test.ts` covers fork calls only. Replace it with negative frame cases in `companion/test/ipc/schemas.test.ts`. Check `server.test.ts` still dispatches file and voice messages to their original slots.
- `game/tests/presentation/pulls` guards the shared cover. A directory deletion alone would miss the preload and the settings hooks.

## Steps

1. Remove office stations, overlays and bindings; keep laptop and PR interactions → verify: `tools/godot-test.sh game/tests/interaction && tools/godot-test.sh game/tests/settings && tools/godot-test.sh game/tests/presentation/pulls`
2. Retire the five frames, fork endpoint and final dispatcher argument → verify: `bun test --cwd companion test/ipc/schemas.test.ts test/ipc/server.test.ts`
3. Check keyboard traversal and remaining desk behavior → verify: `tools/integration.sh keyboard-only && tools/integration.sh rooms`
4. Check for broken imports on both sides → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6 && tools/godot-test.sh game/tests`

## Verification Script (Step-by-Step)

1. Load a profile with a saved notebook binding and inspect the controls list.
2. Walk through the lounge and a room. Tab between the remaining targets.
3. Sit, type B and try the old chord. No notebook opens. Stand and open a PR card.
