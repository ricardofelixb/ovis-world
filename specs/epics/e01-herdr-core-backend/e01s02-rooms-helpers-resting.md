# e01s02 Rooms, helpers, resting agents and labels

```
STORY KEY: e01s02
TITLE:     Rooms, helpers, resting agents and labels
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: A resting pane shows the harness World last saw in it, or "agent" after a restart. World never writes the document or edits existing labels. Only a new hire can be born with `herdr.space` (e01s06). A folder room follows the start folder, not later `cd` commands.

### 1. Business narrative [draft]

A person groups terminals into spaces in Herdr or Alma. World should show the same groups as rooms without touching them.

Agents also start helpers, and Alma puts idle chats to sleep. A helper belongs beside its lead, and a sleeping agent should look at rest, not gone.

### 2. Value statement [draft]

As a player, I want rooms, helpers and sleeping agents to match my Herdr spaces, so that I find each agent where I expect it.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

A connected hc roster from e01s01.

### 5. Main flow and business logic [draft]

1. After subscribing, the companion reads the `herdr-app` document on each connected machine.
2. An agent's room is the space that holds its terminal in that document.
3. The room's name is the space's name.
4. An agent with a rostered ancestor on its own machine through hc `parent` is a helper of the nearest one and shares its room. Keep each machine's desks on its own floors.
5. Model, context, effort and quota come from the `agent.*` labels.
6. A `doc` event for `herdr-app` reads that machine's document again.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. The document doesn't place the terminal. Use `herdr.space` as the room ID, or resolve `herdr.tab` against a known tab in the same machine's document. Prefer the space name, then the part of `where` before " / ", then the ID.
6b. There is no document and no label. The room is the terminal's start folder.
6c. A sleeping status or `alma-rest.sh` keeps the agent seated, idle, with the snippet "Sleeping". Normal input wakes it; no Alma CLI or private state.
6d. A machine's line drops. The companion retains its roster records as stale, the machine and its floors dim, and its desks clear until the machine returns.
6e. The document has an unknown shape. World ignores it and uses the labels.

### 7. Interface elements [draft]

Not applicable. No screen changes.

### 8. Domain model [draft]

Touched: `RosterRow` and `AgentRecord` gain optional `resting`, `effort` and `quota`. `workspaceId` is a space ID or `folder-<16 hex of sha256(start folder)>`.

### 9. Integrations and boundaries [draft]

- herdr-core `doc.get` and labels (perennial, direction: in).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- One `doc.get` per machine per connection, `missed` or `doc` event. No polling.

### 15. Security and compliance *NFR* [draft]

- No `doc.set` or `terminal.label` calls. A passive read cannot claim a space, move a tab or mark a turn seen.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Herdr space becomes a room
  Given a document that places two agents in space "Garden"
  When  World connects
  Then  both sit in one room named Garden

Scenario: Label only (6a)
  Given an agent with `herdr.space` that the document doesn't place
  When  World connects
  Then  it joins that space's room

Scenario: Tab label only (6a)
  Given a terminal with only `herdr.tab` and a matching tab in a known space on its machine
  When  the room is resolved
  Then  the terminal joins that space without claiming the tab or moving anything

Scenario: No Herdr (6b)
  Given two agents started in one folder with plain `hc run`
  When  World connects
  Then  they share a room named after the folder

Scenario: Sleeping Alma pane (6c)
  Given a terminal whose foreground runs alma-rest.sh
  When  the roster updates
  Then  the desk stays, is idle and says Sleeping

Scenario: Lost machine (6d)
  Given a remote machine with agents
  When  `machine.list` says unreachable
  Then  the companion retains its roster records as stale, its machine and floors dim, and its desks clear until it returns

Scenario: Unknown document (6e)
  Given a `herdr-app` value that is not spaces and tabs
  When  World connects
  Then  labels and folders decide the rooms and nothing fails

Scenario: Helper
  Given an agent whose parent is a shell started by another agent
  When  World connects
  Then  it is a helper of that agent

Scenario: Same pane number on two machines
  Given `t7` and `rohan/t7` and a child of `rohan/t7` on rohan
  When  World resolves helpers
  Then  only the remote agent gets that helper, and a missing remote parent never matches the local `t7`

### 18. Out of scope [draft]

- Hiring into a room, which e01s06 adds.
- Showing model and quota on screen, which e01s12 adds.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md
- https://github.com/herdrdev/herdr-app/blob/master/docs/labels.md

## Requirements

#### ADDED: Rooms follow Herdr
World reads `herdr-app`, then `herdr.space` and `herdr.tab`, then the start folder. Grouping never writes any of them.

#### ADDED: Resting panes
A pane that reports sleeping or runs `alma-rest.sh` stays seated as an idle agent.

#### MODIFIED: Seen rule source
**Before:** `model/index.ts` imports status and seen helpers from the Ovis protocol package.
**After:** World owns the small status and seen rules in `companion/src/model/status.ts`. An absent `herdr.seen` is not turn zero.

## Design

- `companion/src/hc/rooms.ts`: `roomOf(terminal, doc)` returns `{ id, name }`. The document is `{ spaces: [{ id, name, tabs: [{ root }] }] }`, where a node has `content.terminal` or `children`. Walk it with type checks, since any client can write it. Its addresses are local to the machine that holds it.
- On a `doc` event check `data.name` and `data.machine` (no `terminal`); call `doc.get {name: "herdr-app", on?}`. Refresh all connected documents after reconnect or `missed` because snapshots contain terminals only. Failed, missing or malformed reads must not hide a desk.
- `companion/src/hc/roster.ts`: follow machine-qualified parent links through non-agents to the nearest rostered ancestor. Resolve bare IDs on the child's machine. Stop at a missing, off-machine or repeated address; never strip a different machine's prefix into a local match. Only then set `parent_pane_id` to the ancestor's bare pane ID. Read `agent.model`, `agent.context`, `agent.effort` and `agent.quota`. The snippet is `status.msg`, else `status.title`, else the terminal title.
- Detect rest before normal command filtering: `status.state` reports sleeping or a basename in `foreground.argv` equals `alma-rest.sh`. Clear rest when the live report or foreground changes back. Do not inspect process-private state.
- `companion/src/model/status.ts`: move `knownStatus`, `rollupStatus`, `seenTurnOf`, `shownStatusOfWord`, `seenFinishBody` and `seenFinishKey` out of the vendored package. `ovis/world.ts` re-exports them until e01s13.

## Dependents and test gaps

- `companion/src/model/index.ts` and its tests in `companion/test/model` use the moved helpers.
- `game/core/presentation/seating.gd` groups desks by `workspaceId`. `game/core/presentation/operations_board.gd` prints `workspaceLabel`. Neither changes.
- `linkHelpers` in `companion/src/model/index.ts` indexes a single machine by pane ID. `game/core/presentation/seating.gd` `_resolve` also stops at floor ownership boundaries. Add nested non-agent ancestry and colliding addresses to `companion/test/hc/roster.test.ts` and cover placement in `game/tests/presentation/seating`.

## Steps

1. Move the status and seen rules into the model → verify: `bun test --cwd companion test/model`
2. Resolve rooms from the document, the label and the folder → verify: `bun test --cwd companion test/hc/rooms.test.ts`
3. Add helpers, resting panes, labels and lost machines to the roster → verify: `bun test --cwd companion test/hc/roster.test.ts`
4. Check a real document, label and parent chain, and that the document version is unchanged → verify: `tools/hc-live.sh rooms`
5. Assert read-only grouping on connect, remote doc change and missed events → verify: `bun test --cwd companion test/hc/roster.test.ts -t read-only`
6. Check companion and machine-local seating → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6 && tools/godot-test.sh game/tests/presentation/seating`

## Verification Script (Step-by-Step)

1. Open Herdr with two named spaces and start World.
2. Each space is a room with the same name.
3. Let an Alma chat go to sleep. Its desk stays and says Sleeping.
4. Compare the Herdr window before and after. Nothing moved.
