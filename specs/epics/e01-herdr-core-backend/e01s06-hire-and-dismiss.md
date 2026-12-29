# e01s06 Hire and dismiss agents

```
STORY KEY: e01s06
TITLE:     Hire and dismiss agents
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      L
```

Accepted limits: A new room takes its folder's name. The hire card doesn't list hc templates. Folder browsing and harness checks need `sh` on the target machine, which hc templates also need on Windows. World places nothing in Herdr's layout, so Herdr decides where the new terminal shows.

### 1. Business narrative [draft]

A player fills an empty desk by hiring an agent into a room, or into a new folder. They clear a desk by dismissing its agent.

Ovis does both through workspaces and tabs. hc starts and ends terminals, and Herdr adopts one that carries a space label.

### 2. Value statement [draft]

As a player, I want to start and end agents from the office, so that I don't have to switch to a terminal app.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The player opens the hire card at an empty desk or the new workspace entry, or confirms a dismissal.

### 5. Main flow and business logic [draft]

1. `hire.options` returns the connected machines, their rooms and the harnesses found there with `command -v` through `machine.exec`.
2. For a new room, the player browses folders. Each step is one `machine.exec`.
3. On confirm, resolve the selected machine, current folder and harness from the catalog again.
4. Make one `terminal.run` call with the command, folder and `no_parent: true`. Include `labels: {"herdr.space": spaceId}` only for an existing Herdr space. Herdr decides where to show it.
5. With a first message, wait for a ready status with `terminal.wait`, then send it once with `terminal.send`.
6. `hire.result` names the new terminal, and the agent takes the chosen desk.
7. For a dismissal, the companion checks that the terminal is the same one, calls `terminal.kill` and reports `closed`.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. The harness can't start. The card says so and nothing is retried.
6b. The agent starts but isn't ready within 60 s, or the send fails. Report assignment failure. If delivery is uncertain, ask the player to check the desk. Never retry it.
6c. The reply to `terminal.run` is lost. The result is `unknown` and World doesn't start a second one.
6d. The folder can't be read. The browser shows that and keeps the current folder.
6e. The desk's agent changed before the kill. Nothing is killed.

### 7. Interface elements [draft]

Context: existing.
Static elements: hire card, dismiss card.
Dynamic elements: folder list, result notice.
The workspace name field goes away.

### 8. Domain model [draft]

Not applicable. No entity changes.

### 9. Integrations and boundaries [draft]

- herdr-core `terminal.run`, `terminal.wait`, `terminal.send`, `terminal.kill`, `terminal.get`, `machine.exec` (perennial, direction: out).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- The catalog arrives within 10 s, or without the machines that didn't answer.
- At most 500 folders per listing.

### 15. Security and compliance *NFR* [draft]

- The harness is chosen from a fixed table, never from game text.
- Paths go as arguments (`sh -c '...' sh "$path"`), never inside the script.
- Codex starts with `--no-daemon`, as the hc manual requires.
- Hire and dismiss keep their once-only request IDs.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Hire into a Herdr room
  Given a room backed by a Herdr space
  When  the player hires Claude Code there
  Then  one terminal starts with that `herdr.space` label and takes the chosen desk

Scenario: Hire into a new folder
  Given a folder the player browsed to
  When  they hire Pi there
  Then  one terminal starts in that folder with no Herdr label

Scenario: First message
  Given a hire with an assignment
  When  the agent reports ready
  Then  the text is sent exactly once

Scenario: Start fails (6a)
  Given a harness that was removed after the card opened
  When  the player confirms
  Then  the result is failed and no terminal is left

Scenario: Never ready (6b)
  Given an agent that shows a login screen
  When  60 s pass
  Then  the result says the assignment failed and the agent stays at its desk

Scenario: Lost reply (6c)
  Given a connection that drops after the call
  When  the card waits
  Then  the result is unknown and `terminal.run` was called once

Scenario: Unreadable folder (6d)
  Given a folder without permission
  When  the player opens it
  Then  the list keeps the current folder and shows the error

Scenario: Dismiss
  Given a lead at its desk
  When  the player confirms
  Then  `terminal.kill` runs once and the desk empties

Scenario: Wrong terminal (6e)
  Given an address whose `created_ms` changed
  When  the player confirms
  Then  the result is unavailable and nothing is killed

### 18. Out of scope [draft]

- Removing finished terminal records with `terminal.rm`.
- Choosing a model or template on hire.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md
- https://github.com/herdrdev/herdr-core/blob/master/docs/commands.md

## Requirements

#### MODIFIED: Hire
**Before:** The Ovis host creates a tab or workspace and starts the agent. It can hold or queue the assignment.
**After:** `terminal.run` starts the agent. The assignment is `sent` or `failed`.

#### MODIFIED: Dismiss
**Before:** Ovis closes the pane.
**After:** Only `terminal.kill` on the confirmed address ends the terminal. hc applies its own child lifetime rules, including `outlive_parent`.

#### REMOVED: Workspace name on hire
**Before:** The card takes an optional name for a new workspace.
**After:** (removed) The room is named after its folder, because World doesn't write Herdr's layout.

## Design

- `companion/src/hc/hire.ts`: `catalog`, `directories`, `hire` and `dismiss`. The harness table is `companion/src/hc/agents.ts`. For an existing room use the space folder when present, else the starting `cwd` of the first live lead by stable address. Do not guess another machine's folder.
- Use fixed `machine.exec {on?, argv, cwd?, timeout}` probes and listings. Check `code`, `timed_out`, `truncated` and decode base64 stdout. `terminal.run {on?, argv, cwd, no_parent: true, labels?}` takes the selected command, including `codex --no-daemon` for Codex. Never set `herdr.tab`, claim a document or issue a second label write.
- `terminal.wait {terminal, timeout: 60}` returns for any state other than working. Send only on `ended: true`, `reason: "status"` and idle or done. Blocked, error, loss, exit or timeout are not readiness. Never force delivery. `spawn_pending` is not permission to re-run. Before kill compare `terminal.get` with the selected machine, address, `created_ms` and live binding.
- `companion/src/ipc/hire.ts` and `companion/src/ipc/dismiss.ts` keep request IDs, field checks and one-at-a-time rules. Give each the four backend functions as an argument, so the Ovis and hc versions share them until e01s13.
- `hire.result.pane_id` is the bare address (`t7`), which matches the roster's `paneId`. `workspace_id` is the room the roster will give it.
- Contract: `hire.result.message_state` gains `sent`. Drop `label` from `hire.create_workspace`. Update `contracts/ipc/v1/message.schema.json`, `golden.json` and `README.md` together.
- `game/core/interaction/hire_card.gd` and `dismiss_card.gd`: say what happened without naming the backend, for example "Agent started. Assignment sent.", and remove `_workspace_name`.

## Dependents and test gaps

- `game/core/presentation/desk_binder.gd` `place_hire` matches `pane_id`, `workspace_id` and `kind` with the roster. A mismatch seats the agent at another desk, so the live check asserts all three.
- `game/tests/interaction/hire.gd` and `game/tests/cards/test_dismiss.gd` assert today's copy and the name field. Update both.
- `companion/test/ipc/hire.test.ts` and `dismiss.test.ts` cover the Ovis versions and stay green except for the removed `label`.
- Gap: `companion/test/hc/hire.test.ts` must exercise remote `on`, room versus folder labels on creation, a blocked wait, `spawn_pending` and lost replies without duplicate run or send. `dismiss.test.ts` checks a changed identity and an identical bare address on a second machine.

## Steps

1. List machines, rooms, installed harnesses and folders → verify: `bun test --cwd companion test/hc/hire.test.ts -t catalog`
2. Start an agent once, label it for its Herdr room and send the assignment once → verify: `bun test --cwd companion test/hc/hire.test.ts`
3. Dismiss only the terminal the player chose → verify: `bun test --cwd companion test/hc/dismiss.test.ts`
4. Update the contract → verify: `bun test --cwd companion test/ipc/schemas.test.ts test/ipc/hire.test.ts test/ipc/dismiss.test.ts`
5. Update both cards → verify: `tools/integration.sh hire && tools/godot-test.sh game/tests/cards`
6. Run, message and kill a stand-in agent on a real core → verify: `tools/hc-live.sh hire`
7. Keep the whole companion green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6`

## Verification Script (Step-by-Step)

1. Hire Pi at an empty desk in a room that is also a Herdr space, with a one-line assignment.
2. It sits at that desk and starts the assignment.
3. Herdr shows it in the same space.
4. Dismiss it. The desk empties and `hc ls` no longer lists it.
