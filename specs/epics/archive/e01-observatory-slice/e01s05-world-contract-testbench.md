# e01s05: Interchangeable world contract and the Test Bench world

## 1. Identity

- Story: e01s05 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 4 · Depends on: e01s04
- Tasks ledger: `e01s05-tasks.yaml` · Story verify: `tools/godot-test.sh game/tests/worlds`

## 2. User story

As Ricardo, I want to switch worlds and keep my agents, their state and my focused session, so worlds are places, not separate apps.

## 3. Context

- architecture.md §7: a world implements WorldContract anchors (arrival, desk_slot_*, board, rack, sound_zone_*, shot_*) and a time/weather receiver.
- Ricardo asked that switching worlds keeps agent identity, state and live sessions.

## 4. Scope delta (ADDED)

- game/core/world_contract.gd, game/core/world_loader.gd (swap scenes, keep link/mirror/focus)
- game/worlds/testbench/ (plain, lit, fast; used by tests, never by art review)
- game/tests/worlds/ contract validator and switch tests

## 5. Dependencies and packages

- [OK] Godot built-ins only

## 6. Impact: dependents and test gaps

- Dependents: e01s06 shots (shot_* anchors), e01s09 Meridian implements the contract, and e01s14 desk slots.
- Test gap: proves world switching keeps the link and the focused terminal view, which roadmap e03 relies on.

## 7. Design

- WorldContract is a validator plus required node names, not a framework: `validate(world: Node3D) -> PackedStringArray` returns missing anchors.
- World-independent state (link, mirror, focus, settings, the focused terminal view) lives in an autoload `Session` and is never parented under a world.
- Switching fades to black over 300 ms (or cuts when reduced motion is on), swaps the scene, places the user at `arrival`, and re-binds desks by agent key.

Reason for Depth:
- The Test Bench world exists so the contract has two implementations from day one, keeping it honest without speculative abstraction.

## 8. Interfaces and data

- `WorldLoader.switch_to(world_id: StringName) -> void`
- `signal world_ready(world: Node3D)`

## 9. Quality bar

- Every world passes the validator in tests.

## 10. Performance budget

- Test Bench loads in under 1 s headless.

## 11. Comfort, accessibility and privacy

- Switching honours reduced motion.

## 12. Failure modes

- A world missing anchors fails validation and is refused at load with the list of missing anchors.

## 13. Cross-platform

- No platform code.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/worlds
- tools/integration.sh world-switch

Manual acceptance:
- none

## 15. Steps

1. World contract validator and Session autoload → verify: `tools/godot-test.sh game/tests/worlds/contract`
2. Test Bench world implementing every anchor → verify: `tools/godot-test.sh game/tests/worlds/testbench`
3. World loader switching while keeping link, mirror and focus → verify: `tools/integration.sh world-switch`

## 16. Out of scope

- A second production world (roadmap e03) and an in-world switcher UI.

## 17. Acceptance criteria

- **AC1.** Both testbench and Meridian (from e01s09) pass the contract validator, and a world missing an anchor is refused with its name.
- **AC2.** Switching worlds mid-scenario keeps the IPC connection open (no new handshake), the mirror rev increasing and the focused agent key unchanged.
- **AC3.** The companion's observe attach for the focused pane is not restarted by a world switch (fake host log shows one attach).

## 18. Verification Script (Step-by-Step)

1. Run `tools/godot-test.sh game/tests/worlds` and `tools/integration.sh world-switch` and confirm both pass.

## 19. Risks

- Anchors chosen too early for later worlds. Mitigation: the contract is a short list, and new anchors are optional by default.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: no in-world world switcher in e01; switching is exercised by tests and a debug key
