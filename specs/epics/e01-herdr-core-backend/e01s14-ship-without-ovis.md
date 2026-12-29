# e01s14 Build and install World without Ovis sources

```
STORY KEY: e01s14
TITLE:     Build and install World without Ovis sources
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: Automated install, rollback and process checks run on Linux x86-64. Cross-build the macOS and Windows companions and check their archive recipes; native launch and SSH sign-in require those environments. hc is a prerequisite, not bundled or managed by World.

### 1. Business narrative [draft]

A player should install Ovis World, open it and find the agents already running in hc. Contributors and the desktop release jobs must be able to build exactly that product from this repository, without fetching a second project.

### 2. Value statement [draft]

As a player or builder, I want the existing app, launchers and update paths to work with a clean hc-only build.

### 3. Actors and permissions [draft]

- Player (internal): installs and launches the same Ovis World application.
- Builder (internal): uses the pinned Godot export templates, Git LFS and Bun.
- Desktop and release jobs (system): test, package and publish existing artifacts.

### 4. Trigger and preconditions [draft]

A clean checkout runs the desktop checks or packages a release. The player starts the installed build with no World configuration.

### 5. Main flow and business logic [draft]

1. Install from the frozen lockfile, typecheck and run the fake-hc suite without a host checkout or running core.
2. Archive the same game and companion revision with checked-in Ghostty, its notices and the existing Godot pin. Do not fetch Ovis at any stage.
3. Build the existing Linux, macOS and Windows formats. Keep the launcher names, `game` and `companion` revisions and `IPC v1`. Drop the Ovis pin line from `VERSION`.
4. Install into the usual directories. A running local core supplies desks. With no core the installed game stays linked to its companion and explains how to connect.
5. Document local and SSH setup, the new trust boundary, controls, dropped features and tests in the source and packaged guides.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. A release is updated or rolled back. Existing config, saved game, voice files and install paths survive.
6b. A checkout has no Ovis clone, cache or credentials. The frozen install, tests and package still succeed.
6c. A machine has no gh, no STT or no running core. The guides explain each prerequisite without offering an Ovis URL or token.
6d. An archive lacks the engine or its licence notices. The packaging test fails before release.

### 7. Interface elements [draft]

Same application, icons, launcher, desktop entry and update channel. `--version` reports game, companion and IPC without a host revision.

### 8. Domain model [draft]

Existing release archive layout plus third-party notices. No new backend pin, boot service or config location.

### 9. Integrations and boundaries [draft]

- Desktop and release workflows (perennial, direction: build).
- Git LFS, pinned Godot and Bun [OK] (perennial, direction: build).
- Existing local hc or the configured SSH endpoint [OK] (perennial, direction: runtime only).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- No fetch, cache or pin of an Ovis repository in either CI workflow or any package target. No hc daemon required to build.
- Compiled companion contains the VT wasm. All package targets retain licence notices and the existing revision and checksum checks.

### 15. Security and compliance *NFR* [draft]

- No user config, IPC token or build environment canary in an archive or log. Tests must not attach to a developer’s socket, including the default runtime directory.
- Explain that the hc socket grants account access; SSH host verification stays on. Never recommend exposing the raw socket.

### 16. UX and accessibility *NFR* [draft]

Use the existing `ovis-world` paths and the Ovis World name on all three platforms. Document the one optional `ssh` key with a host alias, not a command.

### 17. Acceptance criteria [draft]

Scenario: Clean package
  Given a checkout with Godot templates and no Ovis sources
  When  the release tools build the game and companion
  Then  the archive includes the compiled engine and notices and no Ovis revision or fetch

Scenario: Upgrade (6a)
  Given an existing profile and local voices
  When  the user upgrades and rolls back
  Then  data and command paths survive and the original release still launches

Scenario: CI from scratch (6b)
  Given empty vendor caches and no active hc session
  When  the companion workflow runs
  Then  install, typecheck and fake tests pass without an upstream Ovis step

Scenario: First launch (6c)
  Given a packaged Linux install with no core or config
  When  the launcher starts headlessly
  Then  its companion stays linked past the private handshake deadline and exits with the game

Scenario: Required files (6d)
  Given a package source snapshot missing a Ghostty licence
  When  the packaging check runs
  Then  it fails rather than silently omitting the notice

### 18. Out of scope [draft]

- Changing release tags, app identifiers, engine versions, paths or branding.
- Installing hc, adding machines, configuring ssh keys or editing an existing user profile.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md
- https://github.com/herdrdev/herdr-core/blob/master/docs/security.md
- https://github.com/herdrdev/herdr-core/blob/master/docs/machines.md
- https://github.com/herdrdev/herdr-core/blob/master/docs/commands.md
- https://github.com/herdrdev/herdr-core/blob/master/docs/templates.md

## Requirements

#### REMOVED: Pinned Ovis source checkout
**Before:** Build tools, CI caches, package archives and tests require an upstream checkout and emit its revision.
**After:** (removed) The companion builds solely from World sources, the vendored engine and its own lockfile.

#### MODIFIED: Installation and operations
**Before:** Guides require an Ovis URL and describe host capabilities and credentials.
**After:** Start the existing app against local hc 0.1.23 or configure `{"ssh":"workbox"}`. The same install and data roots are used.

## Design

- Delete `tools/fetch-ovis.sh`, `tools/install-ovis.sh`, `tools/pins/ovis.lock`, `tools/tests/ovis-pin.sh` and any remaining Ovis probe launcher. Remove stale ignore rules once generated sources are gone. Preserve the Godot pin and LFS policy. Do not rename `OVIS_WORLD_IPC`, render controls or app binaries.
- `tools/package-common.sh`: retain the HEAD archive, LFS verification, build environment isolation and frozen install. Omit the old script, fetch and pin. Use `package_version` to write the same three lines on every platform. Ship both MIT notices from `companion/vendor/ghostty-wasm` in a `THIRD_PARTY_NOTICES.txt` next to `VERSION` in every distribution. Include it in the explicit Linux tar list and install it alongside the release in `packaging/linux/install.sh`. Remove `OVIS_SRC` from `tools/package-{linux,macos,windows}.sh`.
- `.github/workflows/desktop.yml` and `release.yml`: remove pin path filters, Ovis cache and fetch/verify steps. Keep test fixture LFS pulls, frozen install, tests, typecheck, export templates and release checks. Use the boundary test instead of the old pin test. Do not add a network install of hc to the unit suite.
- `tools/tests/package-linux.sh`: update fixture and real `VERSION`, expected file list, install/rollback checks and canary. Replace the synthetic token name with a generic environment canary. Set `HC_SOCKET` to a nonexistent path under the scratch root in the headless launch environment, even under `env -i`. Do not inherit a real core via `/run/user`. Exercise a missing-notice failure.
- The packager archives HEAD. Make `bash tools/tests/package-linux.sh --snapshot` exercise the pending edits before merge: in a disposable Git fixture snapshot just the archive inputs, packaging scripts, test and LFS attributes from the current working tree. Include new engine files and exclude ignored caches, generated imports and credentials. Use the installed editor, templates and local LFS data. Run the normal package test there, then clean up. Do not change the real index, HEAD or release source selection. Preserve the ordinary no-argument committed-tree check.
- Replace obsolete setup and behavior in `README.md`, `SECURITY.md`, `CONTRIBUTING.md`, the three `packaging/*/README.md` guides, `docs/live-desk.md`, `docs/vr-session.md` and current architecture references. Document local default, SSH alias, native federation, passive observation vs seated resize, local seen, sleeping panes, label quota, gh, local-only voice, screen-based limits and optional isolated tests. Credit Ghostty and its wrapper. Keep historical evidence and unrelated app-name references.

## Dependents and test gaps

- `packaging/linux/ovis-world` prints `VERSION`; `install.sh` checks the first line. `tools/tests/package-linux.sh` currently requires `OVIS_SRC`, reads the old pin and compares an exact archive listing. It would otherwise test the previous commit rather than this change.
- `game/tests/platform/test_launcher.gd` and `game/tests/settings/test_updates.gd` protect launcher paths and update branding. `tools/portability-check.sh` checks platform boundaries and compiles all three companion targets; it does not test a native Windows pipe.
- `.github/ISSUE_TEMPLATE/config.yml` still redirects host bugs to Ovis, and `bug_report.yml` asks for an Ovis host version. Replace those with hc support information, the hc version and harness. Preserve the World security link and privacy warning.
- The old pin test cannot catch a stale CI cache, build hook, direct SDK path or documentation command. Replace it with a focused repository check, `tools/tests/hc-only.sh`, that inspects active source, manifests, workflow steps, issue templates, package recipes and setup guides. Exclude historical material, tests rejecting old frames, legal attribution and brand names. Verify the binary wasm header, notices and no retired script, alias, route or fetch. Include the check in desktop CI.

## Steps

1. Remove the source pin, checkout and CI hooks and retain clean installs → verify: `bun install --cwd companion --frozen-lockfile && bun run --cwd companion typecheck && bun test --cwd companion --parallel=6`
2. Update packaging, VERSION and licence notices across all three targets → verify: `bash -n tools/package-common.sh && bash -n tools/package-linux.sh && bash -n tools/package-macos.sh && bash -n tools/package-windows.sh && bash -n packaging/linux/install.sh`
3. Check cross-builds, launch paths and update branding → verify: `tools/portability-check.sh && tools/godot-test.sh game/tests/platform && tools/godot-test.sh game/tests/settings`
4. Exercise a clean install, rollback, notices and headless launch of the pending release snapshot → verify: `bash tools/tests/package-linux.sh --snapshot`
5. Align setup, privacy and release docs and guard against retired build and runtime dependencies → verify: `bash tools/tests/hc-only.sh && git diff --check`

## Verification Script (Step-by-Step)

1. From the scratch package check, inspect `--version`, launcher, notices and the unmodified profile.
2. Run the compiled companion integration against fake hc with no Ovis checkout. Observe a desk and switch to fullscreen, then release it.
3. Check the three packaged guides for the correct config paths, optional SSH alias and local voice prerequisites.
