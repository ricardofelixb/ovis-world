# e01s19: Spoken spatial reply through Ovis speech and speech interruption

## 1. Identity

- Story: e01s19 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 6 · Depends on: e01s13, e01s17, e01s18
- Tasks ledger: `e01s19-tasks.yaml` · Story verify: `tools/check.sh speech`

## 2. User story

As Ricardo, after I speak to my agent I want to hear its reply from the mascot's mouth as the reply forms, see its jaw move with the words, and stop the speech instantly without stopping the agent's work.

## 3. Context

- Ovis speech: POST /api/speech {text, voice} streams WAV from Kyutai Pocket TTS on the host (apps/host/fork/routes/routes.ts:44 → apps/host/fork/services/speech.ts), offline and free; 21 voices, default 'alba'; SPEECH_MAX_CHARS 1000 (packages/protocol/speech.ts). The host downloads about 200 MB of weights on first start. No readOnly gate on the route.
- Reply text: conversation-delta frames stream live text with reset/final for a watched pane where a producer exists (ACP, Codex, OpenCode, Claude preview, approvals). Otherwise the conversation read after the turn ends gives the reply.
- Fork talk mode speaks only replies to the user's own talk sends (a temporary speaker); subagents and job runners (ovis.view=work) never speak.
- packages/sdk/terminals.ts:372 interrupt() = ctrl+c, which stops work. That is a different control and is not used here.

## 4. Scope delta (ADDED)

- companion/src/voice/reply.ts: after a World send, follows that pane's reply via conversation-watch deltas when available (capability `reply_stream`) or a final conversation read (capability `reply_final`); splits into sentences ≤ 1000 chars; requests speech per sentence in order; streams `speech.chunk` binary frames
- game/core/voice/speaker.gd: AudioStreamGenerator on an AudioStreamPlayer3D at the mascot's mouth bone, Voice bus with ducking, captions as a world-space caption card beside the mascot
- Mouth: jaw and four energy-band visemes from the real audio envelope (RMS + spectral centroid per 20 ms), never from text timing
- Interruption: `Esc`, pressing push-to-talk, or 'Stop speaking' on the caption card sends `speech.stop`; playback fades in 80 ms, pending sentence requests are cancelled; the agent is untouched
- Per-species default voice (sheep: a warm voice chosen in review from the 21 Pocket TTS voices) and a settings toggle 'Speak replies to my questions'
- tools/latency-trace.sh speech: fake host emits a final sentence; measures time to the first audible sample

## 5. Dependencies and packages

- [OK] Ovis /api/speech (Pocket TTS on the host, free, offline)

## 6. Impact: dependents and test gaps

- Dependents: e01s20 accepts the exchange.
- Test gaps: speech for agents without reply text, interruption not touching the agent, and ordering under cancellation are covered by fake-host tests.

## 7. Design

- Speak only replies to sends made from World in this session, matching talk mode. Never subagents or job runners.
- Capabilities per agent decide streaming versus final speech. An agent with neither shows 'Read the reply on the terminal' and stays silent.
- `speech.stop` is a playback control only. A test asserts that no `keys`, `interrupt` or send frame follows it. Stopping work is a different, later control (roadmap e04) with its own confirm.
- Text and audio in memory only, dropped on stop and on close.

Reason for Depth:
- Sentence queue in the companion keeps network timing out of the game; the game only plays chunks and drives the mouth.

## 8. Interfaces and data

- IPC down: `voice.reply.text {agent_key, sentence_id, text, final}`, binary `speech.chunk` (stream id, seq, PCM 24 kHz s16 mono)
- IPC up: `speech.stop {agent_key}`

## 9. Quality bar

- Agent audio and motion inspection (meters, spectrograms and frame-by-frame clip review): voice character, lip/jaw timing, spatial placement at the stool and from 4 m.

## 10. Performance budget

- Final sentence to first audible sample p95 measured on the fake host (goal < 400 ms) and live (recorded).

## 11. Comfort, accessibility and privacy

- Captions for every spoken sentence.
- Speech off by setting; never louder than the voice target.

## 12. Failure modes

- Speech route fails: captions only, with 'Voice unavailable' on the caption card.
- Reply never arrives: nothing is spoken; the terminal remains the source.

## 13. Cross-platform

- PCM through AudioStreamGenerator, portable.

## 14. Test strategy

Automated evidence:
- bun test --cwd companion test/voice/reply.test.ts
- tools/godot-test.sh game/tests/speaker
- tools/integration.sh speech-interrupt
- tools/latency-trace.sh speech

Manual acceptance:
- verify-script: agent-run live spoken exchange with the scratch session from e01s18 (send, hear the reply from the sheep, interrupt mid-sentence, confirm through the roster that the agent kept working), plus agent inspection of the captured audio and jaw clip, in review/approvals/e01s19-voice.yaml with evidence_kind local-live-test and agent-inspection.

## 15. Steps

1. Reply follower with stream and final capabilities → verify: `bun test --cwd companion test/voice/reply.test.ts`
2. Spatial speaker, captions and envelope-driven mouth → verify: `tools/godot-test.sh game/tests/speaker`
3. Interruption that never touches the agent → verify: `tools/integration.sh speech-interrupt`
4. Speech latency trace → verify: `tools/latency-trace.sh speech`
5. Live spoken exchange and voice review → verify: `tools/review-check.sh review/approvals/e01s19-voice.yaml`

## 16. Out of scope

- Barge-in by voice, hands-free turn-taking, stopping work (roadmap e04).
- Speaking replies the user didn't ask for from World.

## 17. Acceptance criteria

- **AC1.** Replies to World sends are spoken sentence by sentence from the mascot's mouth bone, with captions.
- **AC2.** `speech.stop` silences playback within 100 ms and cancels pending sentences, and the fake host log shows no keys, interrupt or send afterwards.
- **AC3.** Agents without reply capabilities stay silent with 'Read the reply on the terminal'.
- **AC4.** Subagents and job runners never speak (scenario assertion).
- **AC5.** Mouth motion comes from the audio envelope (test feeds silence and asserts a closed jaw).
- **AC6.** Fake-host final-sentence-to-audio p95 is recorded, goal < 400 ms.
- **AC7.** The live voice record is honestly labelled and confirms the agent kept working after the interruption.

## 18. Verification Script (Step-by-Step)

1. Run `tools/check.sh speech`.
2. verify-script: ask the scratch session a short question, hear the reply, interrupt it, and confirm in the roster that the agent kept working; write review/approvals/e01s19-voice.yaml.
3. Run `tools/review-check.sh review/approvals/e01s19-voice.yaml`.

## 19. Risks

- Reply text is unavailable for some agent backends. Mitigation: per-agent capabilities and silent fallback to the terminal.
- Pocket TTS cold start on the host delays the first reply. Mitigation: shown as 'Warming voice' and measured separately.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: speech interruption only; stopping an agent's work and voice barge-in come in roadmap e04
