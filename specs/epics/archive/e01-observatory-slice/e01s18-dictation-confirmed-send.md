# e01s18: Push-to-talk dictation (Ovis or offline) and an explicitly confirmed targeted send

## 1. Identity

- Story: e01s18 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P0 · BCPs: 8 · Depends on: e01s03, e01s04, e01s15, e01s16
- Tasks ledger: `e01s18-tasks.yaml` · Story verify: `tools/check.sh send`

## 2. User story

As Ricardo at the guest stool, I want to hold a key, speak naturally, see my exact words on a card at the desk and press Send, so my agent gets what I said and nothing reaches the wrong session or goes out without my say.

## 3. Context

- Ovis dictation: POST /api/voice/transcribe (multipart audio) streams NDJSON {delta|done|polished|error} (apps/host/services/voice.ts:285; packages/protocol/voice.ts). VOICE_MAX_AUDIO_BYTES 10 MiB. No key gives `voice_not_configured` 409 'Set an OpenAI API key for voice input'. base_url is configurable, so a free local OpenAI-compatible STT works with a placeholder key (cross-repo X7).
- The route is owner-only (apps/host/routes/dispatch-table.contract.test.ts:272–273). A paired device token can't use it (cross-repo X3).
- Send: SessionHandle.send(message, {target}) (packages/sdk/sessions.ts:39); terminals.ts:92–106 refuses mismatched targets with `pending_target_changed`; the host fails closed with `session_target_unsupported`. LiveSession.targetRefusal {code, message} explains a null target. Task receipts (packages/protocol/session-turn.ts) include outcome_unknown.
- Fork talk mode (apps/web/src/fork/office/talk.tsx): a take that ended by itself stays unsent until sent or discarded; a held draft blocks sends ('Not sent: send or discard the held input first.').
- Update #5: a parallel job supplies companion/local-stt/index.ts with `transcribeLocal(wav: Uint8Array, signal?: AbortSignal): Promise<string>` and `availableLocal(): boolean`, a free local adapter. This story consumes it as the offline option and doesn't build or change it.

## 4. Scope delta (ADDED)

- game/core/voice/mic.gd: push-to-talk (hold `V` or gamepad shoulder; toggle option) captures 16 kHz mono via AudioEffectCapture on a Record bus only while active, max 60 s, sent as binary `voice.clip`
- Mic indicator: a lit brass mic glyph on the card and a soft tick on start/stop; capture is impossible while the indicator is off (test)
- companion/src/voice/dictation.ts: posts the clip to the configured transcription host and streams `voice.transcript` deltas, the final and the polished text
- Voice host choice (companion settings in local user config, not Ovis): `transcribe_via: auto | vps | local-owner | offline | off`. `auto` tries the configured Ovis transcription, then `offline` when `availableLocal()` is true, then off with the reason shown. `offline` calls `transcribeLocal(wav, signal)` from companion/local-stt behind companion/src/voice/stt.ts, so audio never leaves Omarchy. Cancelling push-to-talk aborts the signal.
- game/core/cards/confirm_card.gd: a world-space card at the desk showing the agent's name and machine, the exact final text (editable by keyboard), 'Send' and 'Discard'; typed composition is also allowed for people who can't or won't speak
- companion/src/ovis/send.ts: sends only with the row's confirmed `target` and the card's `target_binding`; maps results to `action.result` {sent | withdrawn: session changed | refused: <host message> | unknown}
- Prompt card (read-only): when the agent has an unanswered prompt, the card shows the real question and options with 'Answer in Ovis', and Send is disabled
- Capability gating per agent: send requires a confirmed target, no targetRefusal, drive role and no pending prompt; dictate requires a configured voice host

## 5. Dependencies and packages

- [OK] @ovis/sdk sessions.send via companion/src/ovis
- [SUS] companion/local-stt (parallel job, same repo): not yet present at planning; consumed only through its two documented functions behind stt.ts, with a test double in tests, so this story doesn't wait for it
- [OK] Ovis /api/voice/transcribe when configured on the host (optional; owner-only today, X3)

## 6. Impact: dependents and test gaps

- Dependents: e01s19 speaks replies to these sends, e01s20 accepts the exchange.
- Fork contracts mirrored in fake-host tests: packages/sdk/submit.test.ts:43–115 (targeted submit), packages/sdk/sessions.test.ts:68–73, the dispatch-table voice rows, the prompt contract (apps/host/panes/prompt.contract.test.ts:726).
- Test gaps the fork lacks and World adds: binding change between transcript and Send, socket drop mid-send, unconfirmed identity, pending prompt, held draft, voice not configured.
- Dependent outside this plan: companion/local-stt (parallel job). Test gap: its accuracy and speed aren't measured anywhere; this story records word error rate on three bundled synthetic clips made with Pocket TTS.

## 7. Design

- Two-step by construction: the companion has no code path from `voice.transcript` to a send. Only `send.confirmed` from the card triggers one, and it carries the binding captured when the card was shown.
- If the roster row's target or binding changes while the card is open, the card is withdrawn with 'Session changed. Not sent.' and its text is offered for copy only.
- Uncertain outcome (timeout, drop, outcome_unknown): 'Outcome unknown, look at the terminal'. The desk keeps the terminal view running. No retry exists in code.
- Unconfirmed identity: the desk is labelled Terminal and the card explains `targetRefusal.message`; dictation still works for copying the text.
- Privacy: clips and transcripts live in memory only; the card's text is dropped on close; logs record lengths and result codes.
- Auth is optional: sends use whatever access the configured Ovis grants (no token over Ricardo's authorized Tailscale network, or the token named in config). A refusal (401/403/read_only) disables Send with the host's message; nothing is retried with other credentials.

Reason for Depth:
- A single send module with the binding check keeps the safety rule (targeted, confirmed, never retried) in one tested place.

## 8. Interfaces and data

- IPC up: `voice.clip` (binary), `send.confirmed {agent_key, target_binding, text, confirm_id}`
- IPC down: `voice.transcript {clip_id, delta|final|polished}`, `action.result {confirm_id, outcome, message}`

## 9. Quality bar

- Agent inspection of the confirm card's readability and wording at the stool.

## 10. Performance budget

- Push-to-talk release to first transcript text p95 measured on the local STT (recorded, goal < 1.5 s for a 5 s clip).
- Send to receipt on the fake host p95 < 300 ms.

## 11. Comfort, accessibility and privacy

- Typed composition as an equal alternative to speech.
- The card text scales with the text-scale setting and has high contrast.
- Mic only while the indicator is lit.

## 12. Failure modes

- voice_not_configured / 403 from Ovis: `auto` falls back to offline when availableLocal() is true, else dictation is off with 'Voice input isn't set up' and typing still works.
- pending_target_changed / session_target_unsupported: withdrawn, not retried.
- Held draft or pending prompt: Send disabled with the reason.
- transcribeLocal rejects or is aborted: the take is dropped with 'Couldn't transcribe that', nothing is sent.

## 13. Cross-platform

- Mic capture through Godot's audio input per OS; macOS mic permission is noted for e05 packaging (NSMicrophoneUsageDescription in the export preset).

## 14. Test strategy

Automated evidence:
- bun test --cwd companion test/voice
- bun test --cwd companion test/ovis/send.test.ts
- tools/godot-test.sh game/tests/cards
- tools/integration.sh send-errors
- tools/integration.sh unconfirmed-identity
- tools/integration.sh prompt-card

Manual acceptance:
- verify-script: agent-run first live exchange: through the configured Ovis, the implementing agent dictates (a Pocket TTS rendered WAV played into the offline path) 'Please reply with the word ready.' to a scratch agent session it started for the test on Omarchy, never one of Ricardo's working sessions, confirms on the card, and verifies arrival in the roster and the terminal, written to review/approvals/e01s18-live-send.yaml with evidence_kind local-live-test. If no scratch session or Ovis URL is available, the record says the live write wasn't exercised.

## 15. Steps

1. Push-to-talk capture with indicator and clip limits → verify: `tools/godot-test.sh game/tests/voice`
2. Companion dictation client against the fake host's NDJSON route and its error codes → verify: `bun test --cwd companion test/voice`
3. Offline speech via companion/local-stt behind stt.ts, with abort and fallback order → verify: `bun test --cwd companion test/voice/stt.test.ts`
4. Confirm card with typed composition and read-only prompt card → verify: `tools/godot-test.sh game/tests/cards`
5. Targeted send with binding check and result mapping → verify: `bun test --cwd companion test/ovis/send.test.ts`
6. Scenario integration: send errors, unconfirmed identity, pending prompt → verify: `tools/integration.sh send-errors`
7. Unconfirmed identity keeps Terminal and disables writes → verify: `tools/integration.sh unconfirmed-identity`
8. Agent-run first live exchange record → verify: `tools/review-check.sh review/approvals/e01s18-live-send.yaml`

## 16. Out of scope

- Answering prompts (roadmap e02).
- Hands-free conversation and automatic sending (roadmap e04).

## 17. Acceptance criteria

- **AC1.** No send reaches the fake host without a preceding `send.confirmed`, and every send carries a target (fake host log assertion over all scenarios).
- **AC2.** Changing the binding between transcript and Send withdraws the card with 'Session changed. Not sent.' and sends nothing.
- **AC3.** A dropped socket or outcome_unknown shows 'Outcome unknown, look at the terminal', and the fake host log shows exactly one send attempt.
- **AC4.** Unconfirmed identity shows Terminal with the host's refusal message, and Send is unavailable.
- **AC5.** A pending prompt shows the real question read-only with Send disabled.
- **AC6.** Mic capture happens only while the indicator is lit (test asserts no capture frames otherwise).
- **AC7.** voice_not_configured and 403 show their messages, and typed composition still works.
- **AC8.** With Ovis transcription unconfigured and `availableLocal()` true, dictation works through transcribeLocal and no audio is sent to any host.
- **AC9.** Releasing push-to-talk early or cancelling aborts transcribeLocal through its AbortSignal.
- **AC10.** The live exchange record passes `tools/review-check.sh`, is labelled local-live-test, targets a scratch session, or states that the live write wasn't exercised.

## 18. Verification Script (Step-by-Step)

1. Run `tools/check.sh send` (all automated steps).
2. verify-script: start a scratch agent session on Omarchy, dictate 'Please reply with the word ready.' through the offline path, confirm on the card, watch it arrive in the roster and terminal, and write review/approvals/e01s18-live-send.yaml.
3. Run `tools/review-check.sh review/approvals/e01s18-live-send.yaml`.

## 19. Risks

- P0: a send reaches the wrong session. Mitigation: target and binding always sent, withdraw on change, fake-host assertions, never untargeted.
- Voice routes are owner-only (X3). Mitigation: local-owner transcription or typing; transcription produces text only and needs no agent access.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: offline dictation depends on the parallel companion/local-stt adapter; live writes are exercised only on a scratch session; prompts are shown read-only
