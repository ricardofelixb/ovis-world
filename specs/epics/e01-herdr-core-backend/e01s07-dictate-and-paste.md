# e01s07 Dictate and paste images at a desk

```
STORY KEY: e01s07
TITLE:     Dictate and paste images at a desk
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      M
```

Accepted limits: Images over 8 MB are refused, because hc accepts no more. Speech to text needs the local transcriber, which only installs on Linux.

### 1. Business narrative [draft]

A seated player can speak instead of typing, or paste a screenshot for the agent to look at. Neither should submit anything on its own.

Speech to text already runs on the player's PC. hc can put a file beside a terminal on any machine.

### 2. Value statement [draft]

As a seated player, I want to dictate text and paste images into the prompt, so that I can explain things faster than by typing.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The player is seated at an hc agent's desk with input ready, and starts a recording or pastes an image.

### 5. Main flow and business logic [draft]

1. `voice.begin` ties the recording to the current desk and input ID.
2. The clip arrives and the local transcriber returns text.
3. The companion types the text at the desk without Enter and reports `voice.end`.
4. For an image, `image.begin` ties the paste to the desk in the same way.
5. The companion sends the PNG with `terminal.put` and gets the path it has on the agent's machine.
6. It types `@<path> ` at the desk without Enter and reports `image.end`.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. The player stands up, or the agent leaves or blocks before the text is ready. Nothing is typed and the card says why.
6b. The transcriber isn't installed. The recording is refused with the existing hint.
6c. The image is larger than 8 MB. It is refused before any upload.
6d. The upload fails. Nothing is typed.
6e. The player presses Enter while a take or paste is running. The key is dropped, as today.

### 7. Interface elements [draft]

Context: existing.
Static elements: seated panel.
Dynamic elements: recording state, paste result.

### 8. Domain model [draft]

Not applicable. No entity changes.

### 9. Integrations and boundaries [draft]

- herdr-core `terminal.put` (perennial, direction: out).
- Local transcriber process (perennial, direction: both).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- A 1 MB image is typed as a path within 1 s on a local core.

### 15. Security and compliance *NFR* [draft]

- Recordings stay on this PC.
- Images go only to the machine of the desk they were pasted at. hc deletes them with the terminal.
- Text with control characters or line breaks is refused before it is typed.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Dictate
  Given a seated player with the local transcriber
  When  they record a sentence
  Then  the text is typed once and no Enter is sent

Scenario: Paste an image
  Given a seated player at a remote agent
  When  they paste a PNG
  Then  `terminal.put` runs with that agent's address, and `@path ` is typed once

Scenario: Stood up (6a)
  Given a take in progress
  When  the player stands up
  Then  nothing is typed

Scenario: No transcriber (6b)
  Given a PC without the local transcriber
  When  the player records
  Then  the hint about speech to text shows

Scenario: Too large (6c)
  Given a 9 MB PNG
  When  the player pastes it
  Then  an error shows and nothing is uploaded

Scenario: Upload fails (6d)
  Given a terminal that finished
  When  the paste runs
  Then  an error shows and nothing is typed

Scenario: Enter during a take (6e)
  Given a take in progress
  When  the player presses Enter
  Then  no key is written

### 18. Out of scope [draft]

- Talk and Broadcast, which e01s08 adds.
- Pasting files that aren't images.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md

## Requirements

#### MODIFIED: Image paste
**Before:** The image goes to the Ovis host's `pane/image` route.
**After:** For an hc agent it goes through `terminal.put`.

#### MODIFIED: Dictation target
**Before:** Ovis checks the pane and inserts the text with a receipt.
**After:** The companion checks the live roster and its own seat, then writes the text.

## Design

- `companion/src/hc/card.ts`: `hcCard(...)` handles `voice.begin`, `voice.clip`, `voice.cancel`, `image.begin`, `image.paste` and `image.cancel`, and passes other actions to the terminal. It has the methods `main.ts` calls on `deskCard`: `action`, `focus`, `sync`, `enabled`, `missing`.
- Keep the rules from `companion/src/ipc/card.ts`: a clip ID is used once, a clip never picks its desk from the current focus, and one take or paste runs at a time.
- Reuse `companion/src/voice/dictation.ts` with only `offline` or `off` and no host. Do not pass hc settings through `configuredVoice`'s legacy local-owner lookup. A stale hosted setting must not send a clip over HTTP, even before e01s13 removes that branch.
- Use `terminal.put {terminal, name, data}` on channel 0 with a fixed PNG filename and base64 data. The 0.1.23 schema marks `put_begin/chunk/finish/abort` as between cores. `terminal.put` accepts the full federated address and lets hc split the file for transport. Validate the raw size before encoding. Recheck the grant before inserting `@` plus the returned path and a space. No `terminal.send`, synthetic Enter, retry or local file copy.
- Blocked agents: `status.state` is in the roster, so there is no prompt polling.

## Dependents and test gaps

- `companion/src/main.ts` wires the card. `companion/test/hc/companion.test.ts` covers that path.
- `game/core/terminal/desk_input.gd` and `game/core/link/link.gd` already send the frames. Keep the IPC envelope unchanged. Document the 8 MB hc limit separately in `contracts/ipc/v1/README.md` and return a useful `image.end` error over that limit. `game/tests/terminal/test_clipboard.gd` covers the sender, not this upload refusal.
- `companion/test/ipc/send.test.ts` holds the same rules for the Ovis card and stays green. Copy its cases for focus, blur, grant, prompt and abort to the new test.

## Steps

1. Dictate at the desk that started the take → verify: `bun test --cwd companion test/hc/card.test.ts -t dictation`
2. Put an image beside the terminal and type its path → verify: `bun test --cwd companion test/hc/card.test.ts -t image`
3. Wire the card into the companion → verify: `bun test --cwd companion test/hc`
4. Put a real file and read its path back → verify: `tools/hc-live.sh image`
5. Keep the whole companion green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6`

## Verification Script (Step-by-Step)

1. Sit at a desk, record a sentence and send it with Enter yourself.
2. Copy a screenshot and paste it at a desk on another machine.
3. The prompt shows `@` and a path, and the agent can open that file.
