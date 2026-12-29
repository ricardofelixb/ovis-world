# e01s09 Open files that an agent names

```
STORY KEY: e01s09
TITLE:     Open files that an agent names
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: Files need `sh` on the agent's machine, which hc templates also need on Windows. Name search only covers the agent's Git repository.

### 1. Business narrative [draft]

Agents print paths. A player at the desk can click one and read the file, wherever the agent runs.

The Ovis host finds and reads the file today. hc can run a short command on the agent's machine instead.

### 2. Value statement [draft]

As a seated player, I want to open a file that an agent mentions, so that I can check its work without another app.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The player clicks a path in the terminal of the agent they are seated at.

### 5. Main flow and business logic [draft]

1. `file.open` arrives with the agent's key and the path.
2. One `machine.exec` on that agent's machine resolves the path against its current folder and returns the real path, the size and the first 512 bytes.
3. The companion works out the kind from the extension, or from a NUL byte in those bytes, and sends `file.info`.
4. On the game's `file.read` request, read the resolved file on the same machine. Return bytes as `file.chunk`, then `file.end`.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. The path isn't in the agent's folder and is a bare name. `git ls-files` looks for it, and one match opens.
6b. Several files have that name. The card lists up to 10.
6c. The file is missing, unreadable or a folder. The card says which.
6d. The file is larger than 4 MiB. It isn't read.
6e. The player closes the card first. The read is dropped.
6f. The machine is offline or takes over 20 s. The card says so.

### 7. Interface elements [draft]

Context: existing.
Static elements: file viewer.
Dynamic elements: contents, error, list of matches.

### 8. Domain model [draft]

Not applicable. No entity changes.

### 9. Integrations and boundaries [draft]

- herdr-core `file.read` and `machine.exec` (perennial, direction: both).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- A 100 KB local file shows within 500 ms.
- At most 4 MiB per file and 20 s per step, as today.

### 15. Security and compliance *NFR* [draft]

- Only a click at a focused desk opens a file, as today.
- The path is an argument of the script, never part of it.
- A `..` segment is still refused.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Open a file
  Given an agent on a remote machine that printed src/main.ts
  When  the player clicks it
  Then  the card shows that file from that machine

Scenario: Bare name (6a)
  Given a name that exists once in the repository
  When  the player clicks it
  Then  that file opens

Scenario: Same name twice (6b)
  Given a name that exists in two folders
  When  the player clicks it
  Then  the card lists both paths

Scenario: Missing (6c)
  Given a path that doesn't exist
  When  the player clicks it
  Then  the card says not found

Scenario: Too large (6d)
  Given a 5 MiB log
  When  the player opens it
  Then  the card says it is too large and the full read never runs

Scenario: Binary image
  Given a supported image with non-text bytes
  When  the player opens it
  Then  the viewer receives those exact bytes without text conversion

Scenario: Closed early (6e)
  Given a read in progress
  When  the player closes the card
  Then  no bytes reach the game

Scenario: Offline (6f)
  Given an unreachable machine
  When  the player clicks a path
  Then  the card says offline

### 18. Out of scope [draft]

- Editing files.
- Finding names outside a Git repository.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md
- docs/live-desk.md

## Requirements

#### MODIFIED: File lookup and reading
**Before:** The Ovis host describes, finds and streams the file.
**After:** For an hc agent, `machine.exec` resolves the path, `file.read` reads text and `machine.exec` returns binary data from the same machine.

## Design

- `companion/src/hc/files.ts`: keep the two-step IPC. Resolve a regular file using one fixed `machine.exec {on?, cwd, argv: ["sh", "-c", script, "sh", path], timeout: 20}` with `realpath`, `wc -c` and `head -c 512`. Use positional arguments only, handle leading dashes and reject non-regular files. Bind the result to the stream, machine and desk, not a new path from the game.
- On IPC `file.read`, call hc `file.read {on?, path}` for text. Return UTF-8 bytes from `text` with line ends intact. Require the complete line range. For binary data use `machine.exec` with `argv: ["cat", absolutePath]`, never a shell interpolation. Check the actual length against the limit again and reject changed, incomplete or late reads.
- The folder is `foreground.cwd`, else `cwd`, from the roster's `terminal(...)`. `~/` resolves in the script.
- `companion/src/terminal/paths.ts`: move `isAbsolutePath`, `isFilePath` and `fileUriPath` here. `screen.ts` and the old `companion/src/ovis/files.ts` import them from it.
- Exec stdout and stderr are base64. A missing or nonzero `code`, `truncated` or `timed_out` is not success. Map errors to the existing `file.end` values without exposing stderr.

## Dependents and test gaps

- `companion/src/terminal/screen.ts` uses the moved helpers to find links. `companion/test/terminal/screen.test.ts` covers them.
- `game/core/files/file_viewer.gd` needs no change. `game/tests/interaction/test_file_viewer.gd` covers it.
- `companion/test/ovis/files.test.ts` covers the Ovis reader and stays green.
- Gap: `companion/test/hc/files.test.ts` runs the resolver on a temporary folder with spaces, quotes and leading dashes. Cover remote routing, text versus binary, partial results, late cancellation and growth during the read. Use both text and image fixtures in the isolated real-core check.

## Steps

1. Move the path rules out of the Ovis reader → verify: `bun test --cwd companion test/terminal/screen.test.ts test/ovis/files.test.ts`
2. Resolve files and read text and binary data through hc → verify: `bun test --cwd companion test/hc/files.test.ts`
3. Check the viewer → verify: `tools/godot-test.sh game/tests/interaction`
4. Read a file through a real core → verify: `tools/hc-live.sh files`
5. Keep the whole companion green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6`

## Verification Script (Step-by-Step)

1. Ask an agent to print a path from its repository.
2. Sit down and click the path. The file opens.
3. Click a name that exists in two folders. Pick one from the list.
