# e01s17: Layered spatial environmental sound

## 1. Identity

- Story: e01s17 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P2 · BCPs: 5 · Depends on: e01s10, e01s14, e01s16
- Tasks ledger: `e01s17-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s17-audio.yaml`

## 2. User story

As Ricardo, I want the room to sound like a quiet tower studio at night, with rain on the glass, a far city, and only real activity making sounds, so I feel there and can hear when an agent needs me without looking.

## 3. Context

- vision.md Sound: room tone and HVAC hush, rain on glass by weather, muffled city, distant train, lift chime, split-flap flutter only on real changes, real-activity keyboard foley, server fans, mascot vocal tells; speech spatialised from the mascot's mouth; ambience ducks under speech; captions for speech and key cues.
- Godot movie writer with a .png target writes a .wav alongside, so audio is captured deterministically for loudness checks.

## 4. Scope delta (ADDED)

- game/core/audio/: buses Master, Ambience, Foley, Cues, Voice; Voice sidechain-ducks Ambience by 8 dB; Area3D reverb zones (lift, studio, niche); glass occlusion low-pass for city and rain beyond the glazing
- Ambience layers keyed to world time and weather (e01s10): room tone, HVAC, rain intensity (four states, crossfaded), city bed (traffic density by hour), train pass every 9–14 min, aircraft beacon hum
- Event sounds bound to model fields only: board flutter per real flip, a single bell on transition to needs-you, keyboard foley proportional to the observed pane's byte rate, celebration chirp on done-unseen, lift chime
- Captions for key cues ('[bell] Sheep needs you', '[board] updated') and later speech
- art/audio/: CC0 sources (Freesound CC0, Sonniss GDC bundles where the licence allows) and original recordings/synthesis, each in assets/PROVENANCE.yaml; Ogg Vorbis for beds, WAV for one-shots
- tools/audio-check.sh: renders fixed audio scenes via the movie writer and measures integrated loudness, true peak and ducking depth with ffmpeg ebur128

## 5. Dependencies and packages

- [OK] Freesound CC0 only (other Freesound licences excluded)
- [SUS] Sonniss GDC bundle licence must be re-read per bundle before use; skip if it doesn't allow redistribution in a game repo
- [OK] ffmpeg (present, tools only)

## 6. Impact: dependents and test gaps

- Dependents: e01s19 voice uses the Voice bus and ducking, e01s20 accepts audio.
- Test gap: 'sound only on real events' is asserted by scenario replay with an audio event log.

## 7. Design

- Mix targets: ambience about -30 LUFS integrated at the desk, cues -20 LUFS short-term, voice -16 LUFS short-term, true peak ≤ -1 dBTP.
- Bell never loops and has a 60 s per-agent cooldown. Flutter is limited to one burst per row change.
- Mono sources with Godot's 3D attenuation and doppler off. Panning uses the default HRTF-free stereo, tested on speakers and headphones.

Reason for Depth:
- Event sounds subscribe to the same model fields as visual cues (e01s14), so audio can't invent activity.

## 8. Interfaces and data

- `AudioDirector.on_model_patch(patch: Dictionary) -> void`
- `tools/audio-check.sh <scene>` exits 1 outside the loudness targets

## 9. Quality bar

- Agent audio inspection (loudness meters, spectrograms, listening renders) on studio headphones and desktop speakers at night and in rain.

## 10. Performance budget

- ≤ 32 concurrent voices; audio thread budget measured in the bench.

## 11. Comfort, accessibility and privacy

- Captions for every cue that carries meaning, adjustable size.
- No sudden loud sounds: lightning thunder is distant and capped, and off with reduce flashes.

## 12. Failure modes

- Missing audio device: the game runs silent with a settings notice.

## 13. Cross-platform

- Ogg/WAV only, Godot's audio drivers per OS. No OS-specific code.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/audio
- tools/integration.sh audio-events
- tools/audio-check.sh night-rain

Manual acceptance:
- verify-script: agent audio inspection of the night-rain renders at the lift, board and stool (LUFS, true peak, ducking depth, spectrogram for clicks and loops, event-to-sound alignment) in review/approvals/e01s17-audio.yaml (kind audio, evidence_kind agent-inspection).

## 15. Steps

1. Buses, ducking, reverb zones and glass occlusion → verify: `tools/godot-test.sh game/tests/audio`
2. Ambience layers by time and weather, assets with provenance → verify: `tools/assets-check.sh`
3. Event sounds and captions bound to model fields → verify: `tools/integration.sh audio-events`
4. Loudness and ducking measurement → verify: `tools/audio-check.sh night-rain`
5. Agent audio inspection record → verify: `tools/review-check.sh review/approvals/e01s17-audio.yaml`

## 16. Out of scope

- Music score (later polish).
- Binaural HRTF rendering (later; evaluated with VR).

## 17. Acceptance criteria

- **AC1.** With no model events, the audio event log contains no flutter, bell, keyboard or chirp events.
- **AC2.** The bell plays once per transition to needs-you, with a 60 s per-agent cooldown.
- **AC3.** Ambience measures about -30 LUFS ±3 at the desk, voice ducking is 8 dB ±1, and true peak ≤ -1 dBTP across the night-rain scene.
- **AC4.** Every audio file is in provenance with a CC0 or original licence.
- **AC5.** Key cues have captions.
- **AC6.** The agent audio record covers binaural (headphone) and stereo (speaker) renders.

## 18. Verification Script (Step-by-Step)

1. Run `tools/audio-check.sh night-rain` and `tools/integration.sh audio-events`.
2. verify-script: render night-rain at the lift, the board and the stool as binaural and stereo, inspect meters and spectrograms, and write review/approvals/e01s17-audio.yaml as an agent-inspection record.
3. Run `tools/review-check.sh review/approvals/e01s17-audio.yaml`.

## 19. Risks

- Quality CC0 rain/city beds are scarce. Mitigation: layered synthesis and original recordings are allowed and listed as original work.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: no music score in e01; stereo panning without HRTF
