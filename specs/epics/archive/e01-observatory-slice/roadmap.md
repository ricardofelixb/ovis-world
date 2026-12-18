# Path to the full vision (after e01)

e01 is the only planned capsule. The later epics are sketched so e01's boundaries stay honest. Each gets its own
scope-work/slice-tasks/plan-work pass once e01's active stories are accepted on the desktop.

| Epic | Theme | Contents | Gate to start |
|---|---|---|---|
| e01s21 (archived) | VR on wireless Quest | resume the archived story in archived/e01s21-vr-wireless-quest.md: OpenXR, XR Tools spike, WiVRn over Wi-Fi 6 at default resolution, Mobile renderer, interaction parity, sustained 90 FPS delivered, signed headset acceptance | Ricardo un-parks VR; e01s20 accepted |
| e02 | The whole crew | herald, crab, bot, penguin, arch made with the e01 pipeline; up to 12 desks on Meridian's arcs; subagent interns at the front of the parent desk (parent_pane_id); distant-desk LOD (status-only, shared animation instances, impostor monitors); operations board for all machines; in-world prompt answering with prompt_id, a confirm card and trusted-client review | e01 accepted; e02 art review of the cast silhouettes |
| e03 | Worlds | world switcher kept in the lift (floor buttons); a second world with its own personality (candidate: "Tidewater", a timber boathouse studio at the edge of a fjord at dawn); world-specific sound; save per-world desk arrangement by agent key | world contract unchanged since e01s05 |
| e04 | Conversation | streamed spoken replies from conversation-delta; barge-in that stops speech only; a separate "Stop work" control with an explicit confirm (terminal interrupt); hands-free turn-taking with VAD while a desk is focused; Pi live call for Pi agents only through /ws/pi-voice | cross-repo X4 for non-Pi agents; e01 voice measurements |
| e05 | Everywhere | Windows and macOS packaging, signing and hardware validation; Compatibility fallback preset review | e01s07 portability checks green |
| e06 | Clarity and polish | OpenXRCompositionLayerQuad for the focused terminal (world-locked) if the archived e01s21 headset tests show a legibility gain; foveated rendering evaluation; seasonal sky; more city life | e01s21 evidence |

Cross-repo prerequisites X1–X7 are listed in architecture.md section 9. None of them blocks e01: offline speech
through the parallel job's companion/local-stt removes the need for X7, and X3 only matters if voice should go through
vps.
