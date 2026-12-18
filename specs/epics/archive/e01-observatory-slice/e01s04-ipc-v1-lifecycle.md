# e01s04: Versioned loopback IPC v1 and game-owned companion lifecycle

## 1. Identity

- Story: e01s04 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P0 · BCPs: 6 · Depends on: e01s03
- Tasks ledger: `e01s04-tasks.yaml` · Story verify: `tools/integration.sh lifecycle`

## 2. User story

As Ricardo, I want the game to start and stop its companion itself, talk to it over a versioned local channel, and on close leave every agent working, so World is one app to me and never endangers a session.

## 3. Context

- architecture.md §4 defines IPC v1 (loopback WebSocket, random port, one-time token, JSON + binary audio frames, heartbeat, `bye`).
- Godot has WebSocketPeer, OS.create_process and OS.execute_with_pipe, and Bun has Bun.serve with WebSockets.

## 4. Scope delta (ADDED)

- contracts/ipc/v1/*.schema.json for every message in architecture.md §4, plus golden examples
- companion/src/ipc/ server, handshake, heartbeat, backpressure accounting; companion/src/main.ts entry printing `OVIS_WORLD_IPC 1 <port> <token>`
- game/core/link/ (typed GDScript client), game/core/mirror/ (applies snapshot/patch with rev checks), game/platform/companion_launcher.gd (per-OS path and spawn)
- tools/integration.sh: runs the headless game with the testbench world, the real companion and the fake host for a named scenario

## 5. Dependencies and packages

- [OK] ajv (MIT) for schema validation in companion tests, exact pin
- [OK] Godot WebSocketPeer (built in)

## 6. Impact: dependents and test gaps

- Dependents: every game story that shows Ovis state, and e01s05 (world switching keeps the link).
- Test gap: nothing tests that closing the game leaves agents working. This story adds the assertion that the fake host sees only detach frames and no keys, interrupts or stops after `bye`.

## 7. Design

- Loopback WebSocket rather than Unix sockets or named pipes, so the same code runs on Linux, Windows and macOS. Binding to 127.0.0.1 only, and the token is checked on the first message.
- Hello carries {protocol:'ovis-world-ipc', major:1, minor}. A major mismatch gets `incompatible` and the game shows 'Update Ovis World' in the lift.
- The companion exits 5 s after losing the game, so it can't outlive the game. The game respawns a crashed companion after 3 s with exponential backoff up to 30 s.
- Mirror rejects a patch whose base rev doesn't match and asks for a snapshot.

Reason for Depth:
- Separate process, not GDExtension: keeps the Ovis SDK in its native TypeScript runtime, avoids C++, and gives a crash boundary between rendering and networking.

## 8. Interfaces and data

- IPC v1 messages: architecture.md §4
- `Link.state`: starting|connecting|ready|reconnecting|incompatible|stopped (GDScript enum)

## 9. Quality bar

- Schemas are the single source: companion and game tests both validate the same golden files.

## 10. Performance budget

- IPC round trip p95 under 2 ms on loopback (measured in the integration test, reported).

## 11. Comfort, accessibility and privacy

- Token is 256-bit random per launch, held only in memory, never logged.

## 12. Failure modes

- Companion crash: lift shows reconnecting and respawns.
- Port in use: the companion picks another random port.
- Game killed with SIGKILL: the companion exits after 5 s without sending anything to Ovis beyond closing its sockets.

## 13. Cross-platform

- Launcher paths per OS live only in game/platform/companion_launcher.gd (Linux implemented, Windows/macOS paths declared and unit-tested for path building).
- No signals or Unix-only APIs in companion runtime code outside companion/src/platform/.

## 14. Test strategy

Automated evidence:
- bun test --cwd companion test/ipc
- tools/godot-test.sh game/tests/link
- tools/integration.sh lifecycle

Manual acceptance:
- none

## 15. Steps

1. Write v1 schemas and golden examples → verify: `bun test --cwd companion test/ipc/schemas.test.ts`
2. Companion IPC server with handshake, token, heartbeat and backpressure → verify: `bun test --cwd companion test/ipc/server.test.ts`
3. Godot link client and mirror applying snapshots/patches with rev checks → verify: `tools/godot-test.sh game/tests/link`
4. Platform launcher and respawn policy → verify: `tools/godot-test.sh game/tests/platform`
5. Integration: start, reconnect, close with `bye`, and assert no stop/keys/interrupt reached Ovis → verify: `tools/integration.sh lifecycle`

## 16. Out of scope

- Audio streaming content (e01s18/e01s19 use the binary frame type defined here).

## 17. Acceptance criteria

- **AC1.** Game launch spawns the companion, handshake succeeds with major 1, and the mirror reaches the companion's rev.
- **AC2.** A wrong token or a non-loopback connection is refused.
- **AC3.** A major mismatch shows the incompatible state and makes no Ovis calls.
- **AC4.** Killing the companion makes the game show reconnecting and respawn it. The mirror rebuilds from a fresh snapshot.
- **AC5.** Closing the game sends `bye`. The fake host log after close contains only detach frames and socket closes: no keys, interrupt, stop or send.
- **AC6.** Killing the game leaves the companion exiting within 6 s.

## 18. Verification Script (Step-by-Step)

1. Run `tools/integration.sh lifecycle` and confirm exit 0.
2. Read the printed fake-host frame log tail and confirm it has no keys/interrupt/send after `bye`.

## 19. Risks

- P0: an orphaned companion keeps an observe attach open. Mitigation: the 5 s self-exit and the integration assertion.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: Windows/macOS spawn paths are declared and unit-tested but not run on those OSes until roadmap e05
