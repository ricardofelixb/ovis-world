# e01s10: Living city, real-time day/night and atmospheric weather

## 1. Identity

- Story: e01s10 · Epic: e01 observatory-slice · Delta: ADDED (greenfield repo)
- Risk: P1 · BCPs: 7 · Depends on: e01s09
- Tasks ledger: `e01s10-tasks.yaml` · Story verify: `tools/review-check.sh review/approvals/e01s10-time-weather.yaml`

## 2. User story

As Ricardo, I want the city outside to breathe with my local time and the weather, from crisp day to rainy night, so Meridian feels alive and present without distracting from work.

## 3. Context

- vision.md: world time follows local time, night is the hero, dawn/dusk are motivated by the house lights, weather clear/overcast/drizzle/rain, a distant lightning flash disabled by 'reduce flashes', and a city unrelated to agent data.
- LightmapGI is static, so day and night need either two baked sets or a dynamic sun with shadowmask (Godot docs).

## 4. Scope delta (ADDED)

- City: procedural tower massing cards with window-grid emissive shader (seeded flicker, fewer lights after midnight), road light streams, aircraft beacon, train line
- game/worlds/meridian/time_of_day.gd: local time → sun/moon direction, sky, exposure, house-light scene (day/night), with an 20 s pendant fade at transitions under an exposure dip
- Two baked lightmap sets (night: house lights on; day: house lights off, sky only) with the dynamic DirectionalLight3D sun using shadowmask Overlay for moving mullion shadows
- game/worlds/meridian/weather.gd: clear, overcast, drizzle, rain with blends; rain-on-glass and oculus shader (beads, streaks, refraction); wet street reflections; distance haze; optional lightning (off with reduce flashes)
- Shot suites `time-weather` (down-the-meridian and Reading Room views at 07:30, 13:00, 18:45 dusk, 23:00 clear, 23:00 rain, 02:00 overcast) and motion clip `dusk-transition`

## 5. Dependencies and packages

- [OK] Poly Haven CC0 HDRIs only as reference/backplates if used, listed in provenance

## 6. Impact: dependents and test gaps

- Dependents: e01s17 sound (rain level follows weather), e01s16 arrival.
- Test gap: time transitions are visual. A motion clip and its agent inspection record cover them.

## 7. Design

- Two lightmap sets swap behind the exposure dip, and LightmapGI's light_data is switched at runtime. This keeps baked quality both day and night without dynamic GI.
- Weather is a deterministic state machine seeded per session (and fixed per shot), with a settings choice: live (gentle randomness), or a fixed weather.
- The city never uses agent data, so it never suggests activity that isn't real.

Reason for Depth:
- Two baked sets instead of SDFGI/VoxelGI: higher quality and cheaper on the 4090 budget, and they keep the asset set renderer-independent.

## 8. Interfaces and data

- `TimeOfDay.set_override(hour: float)` (tests and shots)
- `Weather.set_state(state: StringName, blend_s: float)`

## 9. Quality bar

- Agent art inspection approves the time-weather suite and the dusk-transition clip.

## 10. Performance budget

- Rain at High keeps the Reading Room path p99 ≤ 16.7 ms.

## 11. Comfort, accessibility and privacy

- Reduce flashes disables lightning and dims glints. Weather can be fixed to clear.

## 12. Failure modes

- Lightmap swap hitch: preload both sets, and the swap happens under the dip. The perf test asserts no frame above 33 ms during the transition.

## 13. Cross-platform

- Shaders avoid platform-specific features.

## 14. Test strategy

Automated evidence:
- tools/godot-test.sh game/tests/time_weather
- tools/shots.sh time-weather --preset high
- tools/perf.sh --preset high --res 2560x1440 --path dusk-transition

Manual acceptance:
- verify-script: agent art inspection of the time-weather suite and dusk-transition clip in review/approvals/e01s10-time-weather.yaml.

## 15. Steps

1. Time-of-day driver with overrides and tests → verify: `tools/godot-test.sh game/tests/time_weather`
2. Procedural city with seeded window life → verify: `tools/shots.sh city --preset high`
3. Day lightmap set and runtime swap under the exposure dip → verify: `tools/perf.sh --preset high --res 2560x1440 --path dusk-transition`
4. Weather states, rain on glass and oculus, wet streets, haze → verify: `tools/shots.sh time-weather --preset high`
5. Motion clips and agent inspection record → verify: `tools/review-check.sh review/approvals/e01s10-time-weather.yaml`

## 16. Out of scope

- Seasons, snow and fog banks (roadmap e06).

## 17. Acceptance criteria

- **AC1.** World time follows the local clock, and overrides render the six suite times deterministically.
- **AC2.** The day/night switch happens under the exposure dip with no frame above 33 ms during the transition.
- **AC3.** Clear, overcast, drizzle and rain blend smoothly. Rain beads and streaks appear on glass and the oculus.
- **AC4.** Reduce flashes disables lightning entirely (test asserts no flash event fires).
- **AC5.** The time-weather suite and dusk-transition clip are approved by agent inspection with matching hashes.

## 18. Verification Script (Step-by-Step)

1. Run the time-weather suite and open the contact sheet.
2. verify-script: watch review/out/motion/dusk-transition.mp4, then write review/approvals/e01s10-time-weather.yaml. as an agent-inspection record
3. Run `tools/review-check.sh review/approvals/e01s10-time-weather.yaml`.

## 19. Risks

- Runtime light_data swapping might not be seamless in 4.8. Mitigation: step 3 tests it first, and the fallback is a dynamic sun over a single night bake for daytime (reviewed for quality).

## 20. Maturity and limits

Maturity: 3 (testable acceptance criteria, runnable verify commands, named dependents, test gaps and risks).

Accepted limits: the city is atmosphere only and never reflects agent data
