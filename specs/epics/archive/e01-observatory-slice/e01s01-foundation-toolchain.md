# e01s01: Repository foundation and pinned toolchain

## 1. Identity

- Story: e01s01 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 5 · Depends on: none
- Tasks ledger: `e01s01-tasks.yaml` · Story verify: `tools/check.sh foundation`

## 2. User story

As Ricardo's planner and the implementing agents, we want a clean two-part repo (Godot game and Bun companion) with a pinned Godot 4.8-stable, typed GDScript enforced and one command that runs every automated check, so every later story builds on a reproducible base on Omarchy that will also run on Windows and macOS later.

## 3. Context

- The repo /home/ricardo/Projects/ovis-world has one commit, 0ae16d0 'Initial commit' (a GitHub bootstrap README.md), plus the Bigpowers runner's `scripts/` symlink into the installed bigpowers package. Both stay intact: README.md is only appended to, `scripts/` is never written, and project scripts live in `tools/` (architecture.md §2).
- Arch's repo has godot 4.7.2, not 4.8, so the official 4.8-stable binary and export templates are pinned by URL and sha256 (architecture.md §3). Blender 5.3.0 and git-lfs 3.8.1 come from Arch packages, and bun is already on the machine.
- Ricardo's cross-platform update: the same project must later run on Windows and macOS, so OS-specific code is isolated from day one.

## 4. Scope delta (ADDED)

- game/project.godot (Forward+, typed GDScript warnings: untyped_declaration, unsafe_* as errors), game/core/, game/worlds/, game/platform/, game/tests/ with an in-repo headless test runner (no addon)
- companion/ Bun + TypeScript strict project (package.json with exact versions, tsconfig strict, `bun test`)
- tools/pins/godot.lock, tools/fetch-godot.sh (sha256-verified, into gitignored tools/bin/), tools/godot.sh, tools/godot-test.sh, tools/check.sh, tools/doctor.sh
- .gitattributes (`* text=auto eol=lf`, LFS patterns for .blend .glb .png .jpg .exr .hdr .wav .ogg .ttf .otf .lmbake), .gitignore (tools/bin, companion/vendor, .godot/, review/out/)
- docs/adr/0001-stack.md (Godot 4.8 + typed GDScript, Bun companion, loopback IPC, no C++ until measured), docs/adr/0002-scripts-dir.md (why tools/ and not scripts/)

## 5. Dependencies and packages

- [OK] Godot 4.8-stable official build (MIT), pinned by sha256
- [OK] Blender 5.3.0 (GPL tool only, its output is ours), Arch `blender`
- [OK] git-lfs 3.8.1, Arch `git-lfs`
- [OK] bun (present), TypeScript (Apache-2.0) as a pinned devDependency

## 6. Impact: dependents and test gaps

- Dependents: every later story uses tools/godot.sh, tools/godot-test.sh and tools/check.sh.
- Test gap: none exists yet. This story creates the runner and proves it fails on a failing test.

## 7. Design

- tools/godot.sh resolves the pinned binary (tools/bin/godot-4.8-stable) and refuses to run another version, so builds don't drift to the system 4.7.2.
- game/tests/runner.gd: a SceneTree script that loads every `test_*.gd` under the given directory, runs `func test_*() -> void` methods with a small assert API, and exits with the failure count. It's small enough that an addon isn't justified.
- tools/check.sh <suite|all> runs the GDScript parse check (`--check-only` per script), headless tests, `bun test`, `bun run typecheck` and the boundary checks added by later stories.
- tools/doctor.sh prints versions of godot, blender, git-lfs and bun, the Vulkan device (vulkaninfo --summary if present), and lists optional hardware (microphone) as present or absent without failing on optional items.

Reason for Depth:
- Custom test runner: Godot has no built-in test framework, and GUT/gdUnit4 add a dependency with its own 4.8 compatibility risk. Thirty lines of runner keep tests headless and dependency-free.

## 8. Interfaces and data

- `tools/godot-test.sh <dir>`: exit 0 when all tests pass, 1 on any failure, 2 on a parse error.
- `tools/check.sh <suite>`: suites foundation, companion, game, all.

## 9. Quality bar

- Typed GDScript everywhere: a script with an untyped declaration fails check.sh.
- No warnings ignored project-wide.

## 10. Performance budget

- Not applicable beyond a headless test run under 60 s for the foundation suite.

## 11. Comfort, accessibility and privacy

- No user data. The repo holds no secrets, and `.gitignore` covers user config.

## 12. Failure modes

- Wrong Godot version on PATH: tools/godot.sh exits 3 with the expected version.
- LFS missing: doctor reports it and check.sh fails the LFS check.

## 13. Cross-platform

- tools/*.sh are Linux-first. Game and companion code use no Linux-only paths (`user://` and Bun path APIs only). The OS-specific launcher code lives only in game/platform/ and companion/src/platform/, checked from e01s07.
- LF line endings everywhere through .gitattributes.

## 14. Test strategy

Automated evidence:
- tools/check.sh foundation
- A deliberately failing sample test proves the runner exits non-zero (tests/selftest).

Manual acceptance:
- none

## 15. Steps

1. Write tools/pins/godot.lock and tools/fetch-godot.sh, fetch and verify the 4.8-stable binary and templates → verify: `tools/fetch-godot.sh --verify`
2. Create game/project.godot with Forward+, typed-GDScript warning levels as errors, and the folder layout → verify: `tools/godot.sh --headless --path game --quit`
3. Add the headless test runner with a passing sample and a self-test that proves failures exit non-zero → verify: `tools/godot-test.sh game/tests/selftest`
4. Create the companion Bun/TS strict project with a sample test → verify: `bun test --cwd companion`
5. Add .gitattributes, .gitignore, tools/doctor.sh and tools/check.sh, plus the two ADRs → verify: `tools/check.sh foundation`

## 16. Out of scope

- Game features, art, and any Ovis code.
- CI: an independent job owns CI. This story keeps `tools/check.sh <suite>` the single entry point CI can call.

## 17. Acceptance criteria

- **AC1.** `tools/godot.sh --version` reports 4.8.stable from the pinned binary, and the script refuses any other version.
- **AC2.** A GDScript file with an untyped variable declaration makes `tools/check.sh foundation` fail. Typed code passes.
- **AC3.** `tools/godot-test.sh game/tests/selftest` passes, and the bundled failing fixture run exits non-zero.
- **AC4.** `bun test --cwd companion` and `bun run --cwd companion typecheck` pass.
- **AC5.** `.gitattributes` routes .blend, .glb, image, audio, font and .lmbake files to LFS, and `tools/doctor.sh` lists versions without failing when optional hardware is absent.
- **AC6.** Nothing is written under `scripts/`.
- **AC7.** README.md and the `scripts/` symlink are unchanged apart from an appended 'Development' section in README.md.

## 18. Verification Script (Step-by-Step)

1. Run `tools/fetch-godot.sh --verify` and confirm the sha256 matches tools/pins/godot.lock.
2. Run `tools/check.sh foundation` and confirm exit 0.
3. Add `var x = 1` to a scratch script under game/tests/selftest/, rerun, confirm failure, then remove it.
4. Run `tools/doctor.sh` and read the versions.

## 19. Risks

- Godot 4.8 download URL layout changes: the lock stores the full URL and sha256, and fetch fails loudly.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: CI is owned by an independent job outside this plan; checks run locally through tools/check.sh, which CI can call
