# Contributing to Ovis World

Bug reports, fixes and new features are welcome. For a large change, open an issue first so we can agree on the approach before you build it.

## Set up

You need Linux x86_64, Git LFS, Bun 1.4.5, curl and unzip. Blender 5.3.0 is only needed for art.

```sh
git lfs install && git lfs pull
tools/fetch-godot.sh
tools/fetch-ovis.sh
bun install --cwd companion --frozen-lockfile
tools/godot.sh --headless --path game --import
tools/doctor.sh
```

`tools/fetch-godot.sh` downloads and verifies Godot 4.8-stable into `tools/bin/`. `tools/fetch-ovis.sh` fetches the upstream Ovis SDK pinned in `tools/pins/ovis.lock` and the Ovis fork speech module pinned in `tools/pins/ovis-fork.lock`. Set `OVIS_SRC=/path/to/ovis` or `OVIS_FORK_SRC=/path/to/ovis-fork` to use local checkouts instead.

Play from source with `tools/godot.sh --path game`, or open the editor with `tools/godot.sh --editor --path game`.

## Test

```sh
tools/check.sh all
tools/portability-check.sh
tools/integration.sh acceptance
```

`tools/check.sh` also takes `game` or `companion` to check one side. `tools/integration.sh acceptance` runs the real game against a fake Ovis host, so it never touches your own agents.

Game tests are `test_*.gd` files that extend `res://tests/case.gd` and assert with `check(condition, message)`. Run one directory with `tools/godot-test.sh game/tests/selftest`.

## Keep it portable

Ovis World ships for Linux, macOS and Windows. Put OS-specific code in `game/platform/` or `companion/src/platform/`. `tools/portability-check.sh` fails if it finds OS checks, process launches or host paths anywhere else.

## Pull requests

- Keep each pull request to one change, and branch from `main`.
- PR titles must follow Conventional Commits, such as `feat(terminal): add search` or `fix: restore focus`, because squash merges drive the changelog.
- Add a test when you fix a bug or change a sensitive flow such as terminal input, hiring or dismissing.
- Attach before and after screenshots for anything you can see in the game.
- Run the checks above and say in the pull request which ones you ran.

By contributing, you agree that your work is released under the [MIT License](LICENSE).
