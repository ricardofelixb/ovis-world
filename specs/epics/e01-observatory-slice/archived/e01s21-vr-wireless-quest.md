# e01s21: ARCHIVED: VR on wireless Quest over Wi-Fi 6 (WiVRn, OpenXR, Mobile renderer, 90 FPS delivered)

## 1. Identity

- Story: e01s21 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P0 · BCPs: 8 · Depends on: e01s20
- Tasks ledger: `e01s21-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s21-wireless-quest.yaml`

## 2. User story

As Ricardo wearing a Quest streamed wirelessly over Wi-Fi 6 from Omarchy, I want to walk into the same Meridian, meet the sheep at true scale, read its terminal in motion, talk to it and hear it from where it sits, comfortably and at a sustained 90 FPS delivered, so the slice works in VR as well as on desktop.

## 3. Context

- Status: ARCHIVED by Ricardo on 2026-12-18 (update #3, 'park the VR story an mark it as archived so we can comback to it later'). Outside the active sequence; no active story depends on it.
- Ricardo's update #2: Quest VR MUST stream wirelessly over Wi-Fi 6 while Omarchy is on gigabit Ethernet; wireless WiVRn testing is explicit for headset acceptance, including comfort, mic, spatial audio, terminal clarity in motion and delivered frame timing. A cable test or desktop simulation can't satisfy it.
- Godot docs recommend the Mobile renderer for any desktop VR project (https://docs.godotengine.org/en/stable/tutorials/xr/setting_up_xr.html). Mobile lacks SSAO, SSR, SSIL, SDFGI, VoxelGI, volumetric fog, TAA, FSR2 and contact shadows; it keeps LightmapGI, ReflectionProbes, MSAA, glow and decals.
- WiVRn (GPLv3, AUR wivrn-dashboard) cautions that NVIDIA latency rises at resolutions higher than default (https://github.com/WiVRn/WiVRn#troubleshooting) and documents the NVENC P2 state; logs at ~/.local/state/wivrn/wivrn-dashboard. WiVRn issue #998 (closed 2026-07-05) fixed VIEW-space quad layers with a projection layer; its layer squasher composites quads before encoding.
- Godot XR Tools 4.6.0 (MIT) notes fixes for Godot 4.7; 4.8 compatibility is unproven.
- Resume prerequisites: e01s20 accepted, Ricardo un-parks VR, a Wi-Fi 6 access point near the play space, the Quest paired with WiVRn.
- Update #4 (agent review) applies to desktop delivery. Wearing the headset can't be done by an agent, so on resumption the headset record is written by the person who wore it (reviewer_kind human), never by an agent on their behalf.

## 4. Scope delta (ADDED)

- game/xr/: OpenXR start (`--xr-mode on`), XROrigin3D rig with true-scale height calibration, seated and standing modes
- Renderer: a Mobile-renderer VR configuration of Meridian on the same assets (baked lightmaps, probes, MSAA 4x), with Forward+-only effects replaced by baked or shader equivalents and reviewed side by side
- Locomotion adapters: teleport along the meridian and to desk anchors, snap turn 30°/45°, optional smooth locomotion with a comfort vignette, height-adjusted seated mode
- Interaction adapters: controller ray and hand ray for the existing Interactable layer; trigger presses Send on the same confirm card; push-to-talk on a controller button with the headset mic
- Terminal clarity: SubViewport monitor first; evaluate world-locked OpenXRCompositionLayerQuad for the focused terminal only if it measurably improves reading in the headset
- Spike first: XR Tools 4.8 compatibility (adopt behind adapters or replace with thin in-project locomotion), WiVRn at default stream resolution with real head motion, a text card legibility check
- tools/vr-session.sh: launches WiVRn session, runs the VR bench path, collects WiVRn logs and Godot frame timing, records network (Wi-Fi 6 link rate, AP), encoder, resolution and bitrate

## 5. Dependencies and packages

- [SUS] Godot XR Tools 4.6.0 on Godot 4.8 (spike decides)
- [OK] WiVRn as an external GPLv3 runtime, not linked or shipped
- [OK] Godot built-in OpenXR

## 6. Impact: dependents and test gaps

- Dependents: roadmap e06 OpenXR quad evaluation uses this story's evidence.
- Relies on desktop choices already made: true scale, world-space cards, pointer adapters, one asset set.

## 7. Design

- Wireless only for acceptance: WiVRn over Wi-Fi 6 with Omarchy on gigabit Ethernet. Cable or desktop simulation runs are diagnostics, never acceptance.
- Default WiVRn stream resolution first; any increase only after measured head-motion latency stays acceptable on NVIDIA.
- Delivered frame timing comes from the WiVRn and OpenXR side, not only Godot's render time.

Reason for Depth:
- Adapters let XR Tools be adopted or dropped without touching interactions.

## 8. Interfaces and data

- `tools/vr-session.sh --path vr-arrival --minutes 10` writes review/vr/out/<stamp>/summary.json

## 9. Quality bar

- Side-by-side desktop Forward+ vs VR Mobile review of the night and close-up suites, approved by agent art inspection in the headset.

## 10. Performance budget

- Sustained 90 FPS delivered on the Quest over Wi-Fi 6 for 10 minutes on the arrival, walk, focus and speech paths (goal, measured, never assumed).

## 11. Comfort, accessibility and privacy

- Comfort: no artificial camera motion in the lift (doors only), snap turn default, vignette on smooth locomotion, seated mode.
- Mic and spatial audio checked in the headset.

## 12. Failure modes

- WiVRn unavailable or Wi-Fi drops: the game falls back to desktop with a notice; agents unaffected.

## 13. Cross-platform

- VR target is Linux only (WiVRn); no other VR platforms.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/xr
- tools/shots.sh night --preset vr-mobile
- tools/vr-session.sh --path vr-arrival --minutes 10

Manual acceptance:
- verify-script: wireless headset acceptance over Wi-Fi 6 with WiVRn: comfort, mic, spatial audio, terminal clarity in motion, delivered frame timing, and a reading test at the guest stool, recorded in review/approvals/e01s21-wireless-quest.yaml. Cable or simulation evidence is rejected.

## 15. Steps

1. Spike: XR Tools on 4.8, WiVRn default resolution, head motion, text card → verify: `tools/review-check.sh review/approvals/e01s21-spike.yaml`
2. XR rig, height calibration and seated mode → verify: `tools/godot-test.sh game/tests/xr`
3. Mobile-renderer configuration and side-by-side review → verify: `tools/shots.sh night --preset vr-mobile`
4. Locomotion and interaction adapters → verify: `tools/godot-test.sh game/tests/xr_interaction`
5. Wireless session timing → verify: `tools/vr-session.sh --path vr-arrival --minutes 10`
6. Wireless headset acceptance record written by the wearer → verify: `tools/review-check.sh review/approvals/e01s21-wireless-quest.yaml`

## 16. Out of scope

- Standalone Quest builds, other VR platforms, cable-only acceptance.

## 17. Acceptance criteria

- **AC1.** The spike record states the XR Tools decision and WiVRn default-resolution head-motion result.
- **AC2.** The same Meridian assets render with the Mobile renderer in VR, approved side by side in the headset.
- **AC3.** Interaction parity: focus, confirm card Send, push-to-talk and speech interruption work with controllers.
- **AC4.** A 10-minute wireless session over Wi-Fi 6 records delivered frame timing against the sustained 90 FPS goal, with network and encoder details.
- **AC5.** The headset acceptance covers comfort, mic, spatial audio and terminal clarity in motion, is written by the person who wore the headset, and cites wireless evidence only.

## 18. Verification Script (Step-by-Step)

1. Run `tools/vr-session.sh --path vr-arrival --minutes 10` over Wi-Fi 6.
2. verify-script: complete the wireless headset checklist and write review/approvals/e01s21-wireless-quest.yaml. as an agent-inspection record
3. Run `tools/review-check.sh review/approvals/e01s21-wireless-quest.yaml`.

## 19. Risks

- NVIDIA encode latency above default resolution. Mitigation: default resolution first.
- XR Tools incompatibility with 4.8. Mitigation: adapters and a thin in-project fallback.

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: archived; when resumed, wireless PCVR over Wi-Fi 6 to Quest via WiVRn on Linux only
