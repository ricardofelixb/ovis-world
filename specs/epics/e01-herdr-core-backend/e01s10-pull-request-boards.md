# e01s10 Read pull requests on the room’s machine

```
STORY KEY: e01s10
TITLE:     Read pull requests on the room’s machine
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: One checkout per room, up to 500 open PRs. No fork account lists, personal review-request ranking, unresolved thread data or speculative reads on other floors. The room machine needs gh signed in.

### 1. Business narrative [draft]

A room can be on a different computer from the player. Its checkout and GitHub sign-in belong there. The board should work with that machine’s ordinary GitHub CLI, without a host or a fork.

### 2. Value statement [draft]

As a player, I want to check a room’s pull requests and pick up a card without copying my GitHub credentials to World.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The game sends `prs.watch` on welcome or a change of floor, page, rooms or pause state.

### 5. Main flow and business logic [draft]

1. Match up to three requested rooms against the current roster. Resolve the checkout on the companion, not from a client path.
2. For each visible, unpaused room, call `machine.exec` with `gh pr list --state open --limit 500 --json …` in that checkout. Use `on` only for a remote machine.
3. Publish `prs.board` with at most eight cards per page. Reuse the existing card states, reasons, ordering and stable opaque IDs.
4. Accept `prs.open` only for a card just offered in that room. Send known facts immediately, then `gh pr view <number> --json …` details for the held card.
5. End detail updates on `prs.close`, replacement or loss of the room. Stop polling on pause, empty watch or disconnect.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. A missing or signed-out gh gives `gh_missing` or `gh_signed_out`. Never start an interactive login.
6b. An offline machine, nonzero exit, timed out, truncated or invalid result marks cached cards stale. No output is treated as a successful empty list unless it decodes to `[]`.
6c. The player changes floors while a request is pending. Ignore the late result. Do not run commands for an unknown room or a guessed card.
6d. A visible PR disappears from a successful list. Check its state by number before showing a three-minute merged stamp or removing a closed card.

### 7. Interface elements [draft]

Existing room board, lamps, page controls and held card. `full` now means gh can supply a body. Leave unavailable optional rows and hints out.

### 8. Domain model [draft]

In-memory room cache keyed by machine, workspace and resolved directory. Keep PR numbers, directory and URLs private until a validated open; directory never goes to the game.

### 9. Integrations and boundaries [draft]

- hc `machine.exec` (perennial, direction: both).
- GitHub CLI [OK] on the room’s machine, `gh pr list` and `gh pr view` (perennial, direction: read).

### 10. Background processes [draft]

Refresh watched rooms every two minutes. Reuse details for five minutes. Back off failed reads. Do not launch a second poll for a pending room.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- At most four background reads at a time. Bound each exec to 20 seconds and finish held reads within the existing 25-second limit.
- No per-card polling for information already in the list. Do not fetch bodies until a player picks up a card.

### 15. Security and compliance *NFR* [draft]

- Only argv arrays built by the companion. No shell, user-supplied repository, token, command, or pasted URL. Set `GH_PROMPT_DISABLED=1`.
- Bound and sanitize untrusted text. Only a credential-free HTTPS github.com URL can be opened. Never forward stderr or log bodies.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Remote board
  Given a space on a remote machine with nine open requests
  When  the player visits both pages and picks up a card
  Then  gh runs there, the pages show eight and one, and only that card receives details

Scenario: Missing tool (6a)
  Given a PC without gh
  When  a room is watched
  Then  its notice is gh_missing and the other rooms continue

Scenario: Failed refresh (6b)
  Given a populated board
  When  exec returns truncated output
  Then  the cards remain and the board is stale

Scenario: Pause or stale selection (6c)
  Given a pending read and an offered card
  When  the game pauses, changes rooms and opens the old ID
  Then  there are no new reads while paused and no details for the old card

Scenario: Merge (6d)
  Given a card missing from a fresh list
  When  view confirms a merge
  Then  its slot shows merged for three minutes, then clears

### 18. Out of scope [draft]

- Changing PRs or logging into GitHub.
- New IPC frames, GitHub SDK, direct GitHub HTTP client or credential forwarding.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md
- https://cli.github.com/manual/gh_pr_list
- https://cli.github.com/manual/gh_pr_view

## Requirements

#### MODIFIED: Room boards and held cards
**Before:** The Ovis host supplies the overview and individual facts. A fork can supply extra page fields.
**After:** World asks plain gh on the room’s hc machine, using the existing five `prs.*` frames.

#### REMOVED: Fork enrichment for hc boards
**Before:** A fork lookup can flag a review request and return a second set of details.
**After:** (removed) No fork calls. Use fields returned by gh and omit unavailable ones.

## Design

- `companion/src/hc/pulls.ts`: handle `prs.watch/open/close` directly. In `main.ts` bind the hc handler to the same IPC callbacks. Share only pure validation, sanitization and sorting that are still useful, not the Ovis scheduler or its response types.
- Use the `herdr-app` space folder, else the starting `cwd` of the first live lead by stable address. Resolve the same folder as hire; discard its cache if the directory changes. No folder means no command. Use the same hc `machine.exec` result handling as files: `stdout` and `stderr` are base64; inspect `code`, `timed_out` and `truncated` before parsing JSON. Do not interpret a login failure as zero PRs.
- Ask list for `number,url,title,isDraft,reviewDecision,mergeStateStatus,statusCheckRollup`. Hash the canonical PR URL to the existing 16 hex ID. Draft wins; failed checks, conflicts and changes requested block; only clean, merge-ready checks qualify as ready. Unknown stays waiting. For view use the cached number and add `state,author,headRefName,baseRefName,body,additions,deletions,changedFiles,createdAt` for `prs.detail`. Keep the 120/6000 character caps and check-name limits.
- Update `contracts/ipc/v1/README.md` with the hc cadence and optional fields. Keep the optional wire shapes the game already understands. Remove the old `ovis/extensions/github.ts` with the old reader in e01s13.
- `tools/hc-live.sh pulls` puts a stub gh on the isolated core’s PATH before starting it. Assert the actual cwd/argv and return synthetic JSON. No network, user checkouts or GitHub account required.

## Dependents and test gaps

- `companion/src/ipc/server.ts` dispatches the three requests. `companion/test/ovis/pulls.test.ts` exercises host reads, not exec errors or routing. Add `companion/test/hc/pulls.test.ts` with a fake clock, two machines sharing a folder name, forged IDs, stale results and max-page checks.
- `game/core/presentation/pr_boards.gd`, `pr_details.gd` and `game/core/interaction/held_card.gd` render partial data. Extend `game/tests/presentation/pulls` and `game/tests/interaction/test_held_card.gd` for full cards without threads or fork flags.

## Steps

1. Map gh list and view results to board and detail frames → verify: `bun test --cwd companion test/hc/pulls.test.ts -t mapping`
2. Bind room reads, paging, pause and validated opens to the IPC handler → verify: `bun test --cwd companion test/hc/pulls.test.ts test/ipc/schemas.test.ts`
3. Check boards and held cards with missing optional fields → verify: `tools/godot-test.sh game/tests/presentation/pulls && tools/godot-test.sh game/tests/interaction`
4. Exercise the room cwd and argv on an isolated core with stub gh → verify: `tools/hc-live.sh pulls`
5. Keep the whole companion green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6`

## Verification Script (Step-by-Step)

1. Watch two fake rooms on different machines with the same directory name. Check their different titles.
2. Pick up a card, put it back before the detail arrives and change floors. No late details appear.
3. Pause, resume and simulate a signed-out gh. Check the notice and retained cards.
