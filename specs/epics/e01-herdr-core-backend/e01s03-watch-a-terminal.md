# e01s03 Watch a live terminal without changing it

```
STORY KEY: e01s03
TITLE:     Watch a live terminal without changing it
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: Passive viewing requires confirmed resize notifications. If a relay cannot deliver them, close the stream and show a clear error. Never try an active attach to get a picture.

### 1. Business narrative [draft]

Looking at a desk should show what its agent is doing right now. The same terminal is often open in Herdr or Alma, so looking must not change its size or type into it.

The engine that draws terminals comes from the Ovis sources today. It stands alone, so World can carry it.

### 2. Value statement [draft]

As a player, I want to read an agent's live terminal in the office, so that I can follow its work without disturbing anyone.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The player focuses an agent's desk, and the agent came from hc.

### 5. Main flow and business logic [draft]

1. The game sends `focus.set` with the agent's key.
2. Call `terminal.attach {terminal, cols, rows, observe: true, resize_notifications: true}` with the roster dimensions. Require `resize_notifications: true` in the reply. These required dimensions do not set the PTY size.
3. hc sends RESIZE with the real grid, then a full paint, then live output.
4. The companion feeds both to the Ghostty engine in order and sends grid and row frames to the game.
5. Every grid frame carries `fixed: true`, so the panel fits its view to the terminal.
6. Leaving the desk sends CLOSE. The last picture stays for a quick return.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. Another window resizes the terminal. hc sends RESIZE and a new paint, and the desk shows the new grid.
6b. The program ends. The desk says "Terminal closed".
6c. The observer stream drops while the program is still running. Retry after 1 s only if still focused on that instance. On `lost`, wait for `restarted` and a live desk before observing again.
6d. The agent's machine is offline. No attach is sent.

### 7. Interface elements [draft]

Context: existing.
Static elements: desk monitor, seated panel.
Dynamic elements: terminal rows, status line.

### 8. Domain model [draft]

Not applicable. No entity changes.

### 9. Integrations and boundaries [draft]

- herdr-core `terminal.attach` stream (perennial, direction: in).
- Ghostty VT engine as WebAssembly (perennial, direction: in).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- First paint of a local 200x120 terminal within 300 ms of focus.
- Bytes are credited only after the engine has parsed them.

### 15. Security and compliance *NFR* [draft]

- An observer sends only CREDIT and CLOSE on the stream. No outbound DATA, RESIZE, FOCUS or terminal-generated replies.
- Terminal bytes stay in memory.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Watch
  Given a live agent at 200x120
  When  the player focuses its desk
  Then  the desk shows its screen, and the core still reports 200x120

Scenario: Resize elsewhere (6a)
  Given a watched terminal
  When  another client makes it 100x30
  Then  the desk shows 100x30 from the next paint

Scenario: Program ends (6b)
  Given a watched terminal
  When  its program exits
  Then  the desk says Terminal closed

Scenario: Stream loss (6c)
  Given a watched live terminal
  When  its stream closes
  Then  one new attach follows and the picture returns

Scenario: Offline machine (6d)
  Given an agent on an unreachable machine
  When  the player focuses its desk
  Then  no attach is sent

### 18. Out of scope [draft]

- Typing, which e01s04 adds.
- Drawing several live desks at once.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/v0.1.23/schema/README.md
- contracts/ipc/v1/README.md

## Requirements

#### MODIFIED: Terminal viewing
**Before:** The companion attaches through the Ovis event socket, and Ovis owns size and acknowledgements.
**After:** For an hc agent it attaches as an observer with resize notifications. The Ovis path stays until e01s13.

#### MODIFIED: Ghostty engine source
**Before:** `tools/fetch-ovis.sh` downloads it with the Ovis sources.
**After:** It is committed under `companion/vendor/ghostty-wasm/` with its licences.

## Design

- `companion/vendor/ghostty-wasm/`: copy `engine.ts`, `module.ts`, `memory.ts`, `rows.ts`, `search.ts`, `types.ts`, `ghostty-vt.wasm` and `package.json` from the pinned tree. `pool.ts` and its tests have no caller here. Name the package `ghostty-wasm`. Add Ovis's MIT licence from commit `6dc5e1db80f1e2e45a4be46ed019d0e860141f17` and Ghostty's MIT licence.
- `.gitignore`: ignore `/companion/vendor/ovis/` and `/companion/vendor/ovis-fork/` instead of the whole folder. `.gitattributes`: mark the new folder `linguist-vendored` and `*.wasm` as `binary`.
- `companion/src/terminal/ghostty.ts`: move `companion/src/ovis/ghostty.ts` here and import the vendored files by relative path.
- `companion/src/main.ts`: bind the focused terminal to the hc client and enable viewing for eligible live rows. Reuse the same `focus.set` and world-update calls for both paths; hc desks do not yet offer a grant.
- `companion/src/terminal/focus.ts`: replace the direct `terminalPool`, `observePane` and `interaction` calls with one argument, `attach(agent, screen, state)`, which returns `{ peer, stop }`. The Ovis trio moves behind one such function. Desk caching, parking and session changes stay as they are.
- `companion/src/hc/terminal.ts`: `hcDesk(client)` returns that `attach`. RESIZE calls `screen.geometry(cols, rows, true)`. DATA goes through one streaming `TextDecoder` per attach to `screen.parse(text, replay)`, with `replay` true for the first DATA after a RESIZE, which is hc's authoritative paint. Pass `display` colours from the local theme.

## Dependents and test gaps

- `companion/src/terminal/screen.ts` and `theme.ts` import the engine. `companion/test/terminal/screen.test.ts` and `theme.test.ts` cover them.
- `companion/src/terminal/focus.ts` is used by `main.ts` and `companion/src/ipc/card.ts`. `companion/test/terminal/input.test.ts` covers the Ovis path and must stay green.
- `game/core/terminal/terminal_view.gd:1009` already reads `fixed`. `game/tests/terminal` covers it.
- `companion/test/hc/terminal.test.ts` must feed split and coalesced RESIZE/paint pairs, including the first paint, a resized grid and a false confirmation. Check credit for consumed DATA only, no passive writes beyond CREDIT/CLOSE and no reattach in the gap between `lost` and `restarted`.
- `companion/test/terminal/focus.ts` runs the compiled companion. Move it to fake hc, because it is the only check that the wasm file ends up in the binary.

## Steps

1. Vendor the licensed engine and import it from the new place → verify: `bun test --cwd companion test/terminal && test -s companion/vendor/ghostty-wasm/ghostty-vt.wasm && ! git check-ignore -q companion/vendor/ghostty-wasm/ghostty-vt.wasm`
2. Give focus.ts one attach argument and keep the Ovis path behind it → verify: `bun test --cwd companion test/terminal/input.test.ts test/ovis/observe.test.ts`
3. Attach observers, apply RESIZE before the paint and reattach on stream loss → verify: `bun test --cwd companion test/hc/terminal.test.ts`
4. Watch through the compiled companion against fake hc → verify: `tools/integration.sh terminal-focus`
5. Check on a real core that watching keeps the grid → verify: `tools/hc-live.sh watch`
6. Keep both sides green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6 && tools/godot-test.sh game/tests/terminal`

## Verification Script (Step-by-Step)

1. Open an agent in Herdr at a normal window size and start World.
2. Look at its desk. The screen matches Herdr.
3. Resize the Herdr window. The desk follows.
4. Run `hc get <t>` before and after looking. The size is the same.
