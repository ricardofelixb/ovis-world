# e01s01 Connect to hc and seat live agents

```
STORY KEY: e01s01
TITLE:     Connect to hc and seat live agents
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      L
```

Accepted limits: World never starts the core. The SSH host must be a Unix machine whose non-interactive shell finds `hc` on PATH, with key or agent login. Rooms are named after folders until e01s02.

### 1. Business narrative [draft]

World shows nothing until an Ovis host is installed, configured and reachable. The agents it should show already run in herdr-core on the same PC.

With no config file, World should find the local core and give every live agent a desk, on a floor per machine.

### 2. Value statement [draft]

As a player, I want World to find my running agents by itself, so that I can open it and see them without setting up a host.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The game starts the companion, and `ovis-world/config.json` is absent or has no `url`. The target is released hc 0.1.23.

### 5. Main flow and business logic [draft]

1. The companion resolves the endpoint: `ssh` from the config, else the local socket or pipe.
2. It sends `hello {generation: 1, framed: true}` as a plain line and switches to frames after the reply.
3. It calls `events.subscribe {}`, then `machine.list`. Use the unfiltered subscription snapshot for the same federated terminal addresses as `terminal.list`, without a second roster poll.
4. It keeps terminals that are `live` and run a known agent or report a status, and publishes one roster per machine.
5. It applies each event to its terminal map and publishes a machine again only when that machine's rows changed.
6. It reads `machine.list` every 5 s, because hc has no event for a lost machine line.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. No core answers. The lift says "herdr-core not found" and the companion tries again every 2 s.
6b. The connection drops later. Desks dim, the state is `reconnecting`, and a new connection starts from a new snapshot.
6c. The config has `ssh`. The companion runs `ssh -T -o BatchMode=yes <host> hc connect` and speaks the same protocol over its pipes.
6d. The config has an Ovis `url`. The old path runs unchanged until e01s13.
6e. A `missed` notification arrives. Its snapshot replaces the map, and older `seq` values are ignored.
6f. A terminal finishes. Its desk empties at once.

### 7. Interface elements [draft]

Context: existing.
Static elements: lift status line.
Dynamic elements: "herdr-core not found".

### 8. Domain model [draft]

Created: an in-memory map of hc `Terminal` records. Touched: `MachineRoster` and `RosterRow`, whose shapes stay.

### 9. Integrations and boundaries [draft]

- herdr-core JSON-RPC over a Unix socket or named pipe (perennial, direction: both).
- OpenSSH client, only with `ssh` configured (perennial, direction: both).

### 10. Background processes [draft]

- Event subscription (event).
- Machine list, every 5 s (scheduled).

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

- `ssh` (config, `ovis-world/config.json`): a host for `ssh <host> hc connect`. Absent means the local core.
- `HC_SOCKET`, `HC_SESSION` and `socket` in hc's `config.toml`: hc's own endpoint rules.

### 14. Quality attributes *NFR* [draft]

- A status event reaches the game in under 100 ms on a local core.
- An event that changes no row sends no patch.
- A frame over 16 MiB closes the connection.

### 15. Security and compliance *NFR* [draft]

- Access is the local account, or the SSH login.
- Accept a nonempty SSH host or alias as a single argument, not a shell command. Reject leading `-`, whitespace and control characters. Invalid config or a failed SSH connection must never fall back to local hc.
- Working folders stay in the companion and are not sent to the game.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Local agents get desks
  Given a running core with one agent and one plain program
  When  World starts with no config file
  Then  the agent has a desk on the local floor and the plain program has none

Scenario: No core (6a)
  Given no core is listening
  When  World starts
  Then  the lift shows "herdr-core not found", and a core started later connects without a restart

Scenario: Dropped connection (6b)
  Given a connected World
  When  the socket closes and comes back
  Then  desks dim, then return from a new snapshot

Scenario: SSH host (6c)
  Given a config with `ssh`
  When  World starts
  Then  the companion spawns ssh with `hc connect`, and unprefixed terminals belong to that host's floor

Scenario: Ovis config (6d)
  Given a config with `url`
  When  World starts
  Then  no hc connection opens

Scenario: Missed events (6e)
  Given a subscriber that fell behind
  When  `missed` arrives with a snapshot
  Then  the roster matches the snapshot and events at or below its seq change nothing

Scenario: Agent exits (6f)
  Given a seated agent
  When  its terminal sends `finished`
  Then  its row is removed, not marked away

### 18. Out of scope [draft]

- Herdr rooms, helpers and labels, which e01s02 adds.
- Terminal contents, which e01s03 adds.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/v0.1.23/schema/README.md
- https://github.com/herdrdev/herdr-core/blob/v0.1.23/docs/security.md
- contracts/ipc/v1/README.md

## Requirements

#### MODIFIED: Backend discovery
**Before:** Without a `url`, the companion reports "Ovis not configured" and stops.
**After:** Without a `url`, it connects to herdr-core. With one, the Ovis path is unchanged until e01s13.

#### ADDED: Live roster from hc
Every live agent on the core and on its connected machines has one row, keyed by machine and terminal address.

## Design

Protocol facts, from the official schema README: every frame is `[channel u32 LE][kind u8][len u32 LE][payload]`, at most 16 MiB. DATA is 0, CREDIT 1 (`u32` consumed bytes), CLOSE 2, RESIZE 3. Channel 0 carries JSON-RPC. A stream starts with 256 KiB of credit.

- `companion/src/platform/hc.ts`: default session `default`, overridden by `HC_SESSION`. Honor `XDG_CONFIG_HOME` and `XDG_STATE_HOME` on both platforms (defaults: `~/.config` and `~/.local/state`, or `%APPDATA%` and `%LOCALAPPDATA%`); look under `herdr-core/` for config and state. Endpoint order: `HC_SOCKET`, else `socket` in hc's `config.toml` (`Bun.TOML.parse`), else `$XDG_RUNTIME_DIR/herdr-core/<session>.sock`, else `/run/user/<uid>/herdr-core/<session>.sock` if that runtime directory exists, else `<state home>/herdr-core/<session>/<session>.sock`. On Windows, `\\.\pipe\herdr-core-<USERNAME, ASCII letters and digits>-<session>.sock`. `tools/portability-check.sh` allows OS and XDG reads only under `platform/`.
- `companion/src/hc/client.ts`: `connectHc(target, signal)` returns `{ core, call(method, params, signal?), stream(method, params, handlers), closed, close() }`. Use `node:net` `createConnection` for both the socket and the pipe. `stream` registers its handlers while it reads the reply, because stream frames can follow the reply in the same chunk. Return credit for consumed stream DATA, not channel 0 or control frames. Use the same stream reader for the subscription: its DATA contains newline-delimited JSON notifications, possibly split or coalesced. A heartbeat is not a change. Reject pending calls on disconnect; never replay mutations. Read RPC error kinds from `error.data.kind`.
- `companion/src/hc/agents.ts`: one table of `{ kind, label, command, apps }` for claude, codex, pi, opencode, agy (app `antigravity`) and the other harnesses the hire card offers today. `agentKind(terminal)` matches `status.app`, then the foreground command. An otherwise unknown reporting program uses its app name or `agent`; plain shells do not get desks.
- `companion/src/hc/roster.ts`: the terminal map and `terminal(machineId, paneId)` for later stories. An address without a prefix belongs to `local`, or to the SSH host's name. `paneId` is the bare `t7`, `terminalId` is `t7:<created_ms>`, `conversationId` is `t7`, `binding` is the `terminalId`, `finish_id` is `turn`, `finish_epoch` is `created_ms`. hc `error` maps to `blocked`, since both need a person. Publish `dismiss` for `finished` and `removed`. For a remote `removed`, read `machine.list` first, so a lost line dims desks instead of emptying them.
- `companion/src/main.ts`: only an existing Ovis `url` keeps the old startup during the migration. Read `ssh` independently of Ovis config validation. A World session opens one backend, never both. No backend registry or shared Ovis protocol facade. Do not enable unmigrated actions on hc desks. Preserve the IPC handshake, snapshot and patch path.
- Keep the machine and the native address together: use `rohan/t7` for terminal calls, `on: "rohan"` for machine-scoped calls, and omit `on` on the directly connected core. Never send just `t7` to operate a remote desk. Process repeated `created` as replace; `lost` revokes grants and waits for `restarted`, not `finished`. A fresh connection resets sequence tracking.
- `game/core/arrival/lift.gd:172`: add "herdr-core not found" to the states it prints.
- `companion/test/fake-hc/index.ts`: a temporary socket that accepts a plain hello then framed RPC. Provide only roster fixtures and call recording now. Add streams and per-method fixtures with the stories that exercise them, not a second implementation of hc.
- `tools/hc-live.sh <name>`: starts a real core with its own `HC_SESSION` and scratch `XDG_RUNTIME_DIR`, `XDG_STATE_HOME` and `XDG_CONFIG_HOME`, unsets `HC_SOCKET` and `HC_TERMINAL_ID`, runs `bun test --cwd companion test/hc/live.test.ts -t <name>` with an explicit isolation guard, then stops only that core on exit (including failure). Skip live tests in normal Bun discovery. The connect case compares the subscription snapshot against `terminal.list` on the scratch core. Resolve bun with `bun -e 'console.log(process.execPath)'` before changing `XDG_CONFIG_HOME`, or a mise shim refuses to run.

**Reason for depth:** `client.ts` hides framing, credit and request matching from ten later callers.

## Dependents and test gaps

- `companion/src/model/index.ts` `reduce` is the only consumer of rosters. Its tests in `companion/test/model` cover identity, away and dismiss, and stay unchanged.
- `companion/src/main.ts` is covered by `companion/test/voice/companion.test.ts` and the tests that spawn it with a `url`. They must still pass.
- `tools/integration.sh arrival` drives `game/core/arrival/lift.gd` with synthetic `link.state` frames. Extend `game/tests/interaction/arrival.gd` with missing-core and reconnected states. Prove real socket → companion → authenticated `world.snapshot` and `world.patch` separately in the subprocess test.
- Gap: cover no-config startup against a private fake socket, never the default session. Exercise failed SSH without local fallthrough, split/coalesced hello and frames, credit, `missed`, sequence reset and `t7` alongside `rohan/t7` in `companion/test/hc/{companion,client,endpoint,roster}.test.ts`. Isolate all existing no-config subprocess tests here too.

## Steps

1. Add the fake hc server and the framed client with calls, streams, credit and errors → verify: `bun test --cwd companion test/hc/client.test.ts`
2. Resolve the local socket, the Windows pipe and the ssh command → verify: `bun test --cwd companion test/hc/endpoint.test.ts`
3. Turn terminals, machines and events into rosters → verify: `bun test --cwd companion test/hc/roster.test.ts`
4. Use hc in main.ts when no url is set, and print the not-found state in the lift → verify: `bun test --cwd companion test/hc/companion.test.ts && tools/integration.sh arrival`
5. Add tools/hc-live.sh and check the client against a real isolated core → verify: `tools/hc-live.sh connect`
6. Keep the whole companion green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6`

## Verification Script (Step-by-Step)

1. Start World in a disposable profile without a config file, pointing it at an isolated hc session with fixture agents.
2. Each agent has a desk on its machine's floor.
3. Run `hc ls` and compare the live agents.
4. Stop World. `hc ls` lists the same terminals at the same sizes.
