# ovis-world
Ovis World, a native 3D desktop office for Ovis

## Development

On Linux x86_64, install Git LFS, Bun 1.4.5, curl and unzip. Blender 5.3.0 is for art work. From the repository root:

```sh
git lfs install
tools/fetch-godot.sh
bun install --cwd companion --frozen-lockfile
tools/doctor.sh
tools/check.sh foundation
```

The fetcher verifies the official Godot 4.8-stable editor and export template archive in `tools/bin/`. Run `tools/fetch-godot.sh --verify` to recheck them. Delete a damaged archive before downloading it again. Open the project with `tools/godot.sh --editor --path game`.

Run `tools/check.sh all` for both projects or choose `game` or `companion`. For a single test directory, run `tools/godot-test.sh game/tests/selftest`. Add `test_*.gd` files extending `res://tests/case.gd` with synchronous `func test_*() -> void` methods. Use `check(condition, message)` for assertions. The runner exits 1 on failure and 2 on parse errors.
