# e01s08 Talk, Broadcast and Replay

```
STORY KEY: e01s08
TITLE:     Talk, Broadcast and Replay
TYPE:      Story
PARENT:    e01-herdr-core-backend
STATUS:    Refined
AUTHOR:    planner           DATE: 2026-12-28
MATURITY:  4
SIZE:      L
```

Accepted limits: World speaks after the turn ends, not while the agent still writes. An agent that reports no status can receive a message, but its answer isn't spoken. The spoken text is cut from the screen and can include a line of interface text.

### 1. Business narrative [draft]

A walking player can speak to an agent, to a whole room, or hear an agent's last answer. That is what makes World more than a wall of screens.

hc delivers a message once and counts turns, so World can tell when the answer is ready and read it from the screen.

### 2. Value statement [draft]

As a player on my feet, I want to speak to agents and hear them answer, so that I can direct them without sitting down.

### 3. Actors and permissions [draft]

- Player (internal): walks the office and acts on agents.
- herdr-core (system): owns terminals, machines and files. Any client on its socket has full access.

### 4. Trigger and preconditions [draft]

The player aims at an agent and records, starts a broadcast, or asks for a replay. Local voices are installed.

### 5. Main flow and business logic [draft]

1. `talk.begin` ties the recording to one agent. `broadcast.begin` ties it to up to 12 leads.
2. The local transcriber returns the text.
3. The companion calls `terminal.send` once per agent and keeps the `turn` it returns.
4. It reports `voice.end`, with counts for a broadcast.
5. For a talk with a voice, it waits until the agent's `turn` passes the returned one.
6. It reads the visible screen, cuts the answer after the spoken prompt and plays it.
7. `speech.replay` reads and plays the last answer of an agent at rest, without sending anything.

Interruption point: N/A

### 6. Alternative flows and exceptions [draft]

6a. The agent is blocked. Nothing is sent and the card says to resolve the prompt at the desk.
6b. The agent is a sleeping Alma pane. Nothing is sent, because the script would swallow the text. The card says to sit down and press Enter to wake it.
6c. hc can't confirm the send. The card says to check the desk, and nothing is sent again.
6d. The agent blocks, fails or leaves before it answers. The take ends without speech.
6e. Nothing can be cut from the screen. World speaks `status.msg`, or says there is no reply to play.
6f. One target of a broadcast leaves while the player talks. The others still get the text.
6g. The player talks to another agent or presses Esc. Playback stops.

### 7. Interface elements [draft]

Context: existing.
Static elements: voice card.
Dynamic elements: send result, captions, sleeping hint.

### 8. Domain model [draft]

Not applicable. No entity changes.

### 9. Integrations and boundaries [draft]

- herdr-core `terminal.send`, `terminal.read` (perennial, direction: both).
- Pocket TTS on this PC (perennial, direction: both).

### 10. Background processes [draft]

Not applicable. Nothing runs outside the flow above.

### 11. Notifications [draft]

Not applicable. No message leaves the app.

### 12. Audit and logging [draft]

Not applicable. World keeps no audit trail and never logs terminal text, prompts or paths.

### 13. Solution variabilities [draft]

Not applicable. No setting.

### 14. Quality attributes *NFR* [draft]

- Speech starts within 1.5 s of the turn ending with a warm engine.
- `terminal.read` asks for zero history. A passive read must never scroll a fullscreen app to reconstruct prior output.

### 15. Security and compliance *NFR* [draft]

- A message is never sent twice for one recording, whatever the error.
- `terminal.send` is called without `force`, so hc refuses an agent that waits for permission.
- Lines that look like credentials are not spoken.

### 16. UX and accessibility *NFR* [draft]

Not applicable. Copy and controls stay as they are.

### 17. Acceptance criteria [draft]

Scenario: Talk and hear the answer
  Given an idle agent and installed voices
  When  the player records a question
  Then  the text is sent once, and the answer after it is played when the turn ends

Scenario: Broadcast
  Given three leads in a room
  When  the player records with Alt+V
  Then  each gets the text once and the result says 3 sent

Scenario: Replay
  Given a done agent
  When  the player taps R
  Then  its last answer plays and nothing is sent

Scenario: Blocked (6a)
  Given an agent that asks for permission
  When  the player talks to it
  Then  nothing is sent and the card points to the desk

Scenario: Sleeping (6b)
  Given a desk that runs alma-rest.sh
  When  the player talks to it
  Then  nothing is sent and the card says how to wake it

Scenario: Unconfirmed send (6c)
  Given a connection that drops during the send
  When  the error arrives
  Then  the card says to check the desk and `terminal.send` ran once

Scenario: Agent leaves (6d)
  Given a sent message
  When  the terminal finishes
  Then  the take ends without speech

Scenario: Nothing to read (6e)
  Given a done agent with an empty screen and no message
  When  the player taps R
  Then  the card says No reply to play

Scenario: Target leaves (6f)
  Given a broadcast to two leads
  When  one leaves during the recording
  Then  the other gets the text and the result says 1 sent, 1 skipped

Scenario: Stop (6g)
  Given an answer that is playing
  When  the player presses Esc
  Then  the sound stops

### 18. Out of scope [draft]

- Speaking while the agent still writes.
- Waking a sleeping pane from a distance.

### 19. Open questions [draft]

None.

### 20. References [draft]

- https://github.com/herdrdev/herdr-core/blob/master/schema/README.md
- contracts/ipc/v1/README.md
- https://github.com/herdrdev/herdr-core/blob/master/docs/commands.md

## Requirements

#### MODIFIED: Talk delivery
**Before:** The companion opens an Ovis submit socket and checks the pane, prompt and permission through several routes.
**After:** For an hc agent it calls `terminal.send` once. hc waits for drafts and refuses blocked agents.

#### MODIFIED: Spoken answer
**Before:** World follows the transcript and starts to speak before the turn ends.
**After:** For an hc agent it speaks the answer once the turn ends.

## Design

- `companion/src/hc/card.ts`: add `talk.begin`, `broadcast.begin`, `broadcast.drop` and the speech actions. Check a target once at begin and once before the send, by `stamp`, `terminalId`, status and `resting`.
- `companion/src/hc/speech.ts`: `answer(agent, turn, prompt, voice)` checks the current roster before waiting for updates so it cannot miss a fast turn. Use `terminal.send`'s `turn` at delivery as the baseline. `started` may be null and is not an answer. Finish without speech on missing status, cancellation, session change, failure or a bounded wait expiring. `replay(agent, voice)` does not wait. Both read `terminal.read {terminal, lines: 0}` and reuse the same `lastAnswer` and redaction as previews. End a silent take with the existing final empty reply, not a second send.
- `companion/src/voice/reply.ts`: export `player`. `voicePreview` and `player` stay, and the transcript code around them goes in e01s13.
- Map hc errors: `blocked` to "Resolve the prompt at the desk first.", `not_found` and `finished` to "Agent changed or unavailable. Check the desk.", anything else to "Couldn't confirm delivery. Check the desk before resending."

## Dependents and test gaps

- `game/core/interaction/gaze_voice.gd` reads `voice.end`, `voice.reply.text` and `speech.chunk`, and needs no change. `game/tests/interaction/test_gaze_voice_submit.gd` and `test_gaze_voice_broadcast.gd` cover it.
- `companion/test/voice/talk.test.ts`, `broadcast.test.ts` and `reply.test.ts` cover the Ovis versions and stay green.
- `companion/test/voice/gaze.ts` and `latency.ts` run the real game and engine with the fake Ovis host. Move both to fake hc.
- Gap: `companion/test/hc/card.test.ts` adds the sleeping pane and lost acknowledgement. `speech.test.ts` checks a turn that beats the RPC reply, a missing status, a cancelled take and zero-history reads.

## Steps

1. Send a talk or a broadcast exactly once, with every refusal → verify: `bun test --cwd companion test/hc/card.test.ts`
2. Speak the answer when the turn ends, and replay on request → verify: `bun test --cwd companion test/hc/speech.test.ts`
3. Run the voice flow in the real game against fake hc → verify: `env -u GAZE_SHOTS tools/integration.sh gaze-voice && tools/latency-trace.sh speech`
4. Check the game side → verify: `tools/godot-test.sh game/tests/interaction`
5. Send to a stand-in agent on a real core and see its turn advance → verify: `tools/hc-live.sh talk`
6. Keep the whole companion green → verify: `bun run --cwd companion typecheck && bun test --cwd companion --parallel=6`

## Verification Script (Step-by-Step)

1. Aim at an idle agent, tap V, ask a short question and tap V again.
2. The agent starts to work. When it finishes, World reads its answer aloud.
3. Tap R at another agent. Its last answer plays.
4. Tap Alt+V in a room and speak. Each lead gets the text once.
