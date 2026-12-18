# Ovis World: Meridian, the first world

Owner of creative direction: planner, on Ricardo's mandate ("full creativity freedom", "very high standards").
This document is the art and experience bible that every e01 story cites. Story specs carry the testable parts.

## The idea in one line

It's 11 PM. You step out of a private lift onto floor 41 of Meridian, a quiet glass-and-concrete studio high above a
rain-dark city. A warm brass lamp and a raised flag tell you which desk needs you. A wool-white sheep looks up from a
real terminal and waves. You walk over, read the screen, speak, watch them get back to work, and leave them working.

## Personality

"The night shift at a place that cares." Meridian is calm, adult and crafted, not sci-fi and not cute-cluttered. The
mascots bring the warmth, and the architecture is restrained enough to let them. Two references guide the personality
(they shape it but must not be copied): Nordic civic architecture with board-formed concrete and oak, and the hush of an
observatory dome at night. Nothing in Meridian copies an existing game, film set or building.

## Place, scale and framing

- **Tower top.** A cantilevered studio, 24 m × 14 m with a 4.2 m ceiling. Three walls are floor-to-ceiling low-iron
  glass with bronze mullions at 1.5 m centres. The floor sits about 160 m above the city, so streets read as rivers
  of light and no single building dominates.
- **The oculus.** A 5 m round skylight sits above the operations board. It is the observatory nod: rain beads on it
  and the moon crosses it. It is visible from the lift on arrival.
- **The meridian line.** A 12 mm brass inlay runs in a straight line through the smoked oak floor from the lift door
  to the operations board. It is the room's spine and its wayfinding: desks sit along gentle arcs off it.
- **Human scale.** Eye height is 1.65 m standing and 1.20 m seated. Desk tops are at 0.74 m and the guest stool seat at
  0.65 m. The mascots' seated eye height is about 1.15 m, so on the stool you meet their gaze level. Any object a hand
  touches has true-scale dimensions, so VR feels right without fudging.
- **The e01 footprint.** The slice builds the lift lobby, the operations board under the oculus, the "Reading Room"
  window bay holding the one exquisite desk, and the server niche, all at final quality. The rest of the floor stays
  dark behind a smoked-glass partition and a curtain of real city light. It is a deliberate architectural pause, not
  gray box.

## Materials (PBR, physically based light units)

| Surface | Material | Notes |
|---|---|---|
| Floor | Smoked white oak planks, 180 mm, matte oil | Subtle roughness variation keeps lamp reflections soft, never mirror-like |
| Spine | Brushed brass inlay | Anisotropic-looking highlight through a roughness map |
| Ceiling | Board-formed concrete coffers | Plank imprint normal map, AO baked |
| Walls | Charcoal wool felt acoustic panels | Fuzz/sheen through rim term, no hard specular |
| Lift | Walnut veneer, bronze trim, travertine threshold | Floor indicator in warm nixie-like digits |
| Desk | Solid walnut top, blackened steel legs, leather blotter | Brass task lamp, ceramic mug, linen-bound notebook |
| Glass | Low-iron, 2–4% reflectance | Reflection probes, rain layer shader |
| Plants | Monstera and olive in raw ceramic pots | Wind-free and still. Plants inside don't sway |

## Light and time

- **Clock.** World time follows the user's local time. Arriving at 11 PM shows night.
- **Night (hero).** The key light comes from pools of 2700 K brass task lamps and linear slot pendants over desks, with
  no ceiling floods. Fill comes from the city glow (sodium amber streets, cool blue towers) and a moon through the
  oculus. Exposure sits around EV 3–5 with a gentle filmic curve (AgX), so blacks stay rich but never crushed.
- **Day.** Soft north light, a moving sun with cast shadows through the mullions, and lamps off except the attention
  lamps.
- **Transitions.** At dawn and dusk the building's own lighting scene changes: pendants fade over 20 s as the baked
  lighting set swaps under an exposure dip. It is motivated in-world (the house lights come up), not a sky gimmick.
- **Weather.** Clear, overcast, drizzle and rain states with smooth blends. Rain beads and streaks on the glass and
  the oculus, wet streets brighten their reflections, and haze softens the distant towers. A rare distant lightning
  flash exists, off whenever "reduce flashes" is on.

## The living city

Fictional, procedural and cheap. Tower massing cards with window grids flicker on and off over the evening (fewer
lights after midnight). Traffic is light streams along river-like roads with real day/night density. A slow aircraft
beacon passes about every three minutes, and a distant train line is heard and seen. Nothing in the city is tied to
agent data. It is pure atmosphere.

## Palette (night)

| Role | Hex | Use |
|---|---|---|
| Ink sky | #0E1A2B | City night base |
| Sodium | #FFB35C | Streets, warm city fill |
| Lamp | #FFC98A | 2700 K task light |
| Brass | #B08D57 | Spine, lamp, flag, trim |
| Oak | #8A6A4A | Floor |
| Concrete | #9C9A94 | Ceiling |
| Felt | #2E2F33 | Walls |
| Needs you | #FFB000 | Attention, never by colour alone (flag + wave + bell) |
| Working | #7FD6FF | Monitor spill only, from real terminal output |
| Shipped | #8BD17C | A brief done celebration, then rest |

## Mascots: the Pixel Office cast, made physical

The fork's species and moods carry over exactly. `herald`, `crab`, `bot`, `penguin`, `arch` and `sheep` map to agents
as in apps/web/src/fork/office/Pet.tsx:29 and piPets.tsx. The moods `stab` (working), `angry` (blocked), `happy`
(done) and `content` (otherwise) are reinterpreted with weight and restraint:

- **Style.** Designer vinyl meets felt: soft forms, crisp silhouettes, about 0.85 m tall seated, with a 1 : 1.6 head-to-body
  ratio. Each species keeps its fork colours and props (the herald's badge and wings, the crab's claws, the bot's
  screen face and legs, the penguin's round badge, the arch's gradient cube head, the sheep's coral badge).
- **e01 cast.** "The Sheep". A cream bouclé fleece (sculpted curl normals plus a fuzz rim shader, no hair system), a
  walnut-brown face (#4A3B33), a coral enamel badge (#E8744F) on a knit lanyard, felt hooves, glossy eyes with lids
  and catchlights, and ears that perk when listening. The sheep is the fork's fallback species, so every agent can be
  shown honestly until e02 adds the rest of the cast.
- **Real behaviour only (no fake work):**
  - *Working.* Typing intensity follows the real terminal byte rate of that pane. With no recent output the sheep
    takes a thinking pose (chin on hoof, eyes on the screen) rather than typing. On the focused desk, eye gaze follows
    the real cursor row.
  - *Blocked.* The sheep turns to the user's position, lifts the brass flag, gives one wave per approach and then a
    patient look. A soft bell sounds once at the transition. It does not loop.
  - *Done, unseen.* One celebration (a paper plane, a small fist pump), then coffee. Once you have looked at the desk
    it shows rest.
  - *Idle.* Coffee, stretching, glancing at the rain.
  - *Unknown or offline.* Still and lamp low, with the nameplate dot hollow. It never pretends.
- **Presence.** Weight shifts on the stool, contact-correct hooves on keys and mug, and seat compression. Gaze leads
  the head by 120 ms. Blinks follow a natural distribution. When you come within 2.5 m the sheep gives a glance and a
  small nod.
- **Voice.** Short non-verbal vocal tells (a breath, a "hm?"), plus the agent's spoken reply through Ovis speech from
  the mascot's mouth. The jaw and visemes are driven by the real speech audio envelope.

## Interaction principles

1. **In-world first.** Information lives on things: the monitor, the nameplate, the lamp, the flag, the board and the
   rack. Overlays are reserved for confirmation cards, captions and settings.
2. **Readable at a glance, legible up close.** At 10 m you can see who needs you. At the guest stool you can read every
   character.
3. **Nothing irreversible without a confirm card.** A prompt is sent only after you see the exact words and press
   Send.
4. **Restraint.** No floating arrows, no outlines, no confetti storms. Hover gives a warm rim and nameplate lift.
   Focus gives an audio duck and a framing ease.
5. **Comfort and access are defaults, not modes.** See e01s13 (motion) and e01s16 (comfort and accessibility).

## Arrival

The game opens on black with sound: rain on glass and a far city. It fades into the walnut lift cab while the brass
floor indicator ticks 39, 40, 41, honestly tracking the companion connecting to Ovis and the world model arriving. It
stops at 41 when the state is ready. If Ovis can't be reached, it stops with "Ovis unreachable, retrying" and the doors
still open. The doors part with a low chime. In VR (archived story e01s21) there is no cab motion, only the doors. You face straight down the
meridian line to the board under the oculus, the city behind it. The Reading Room desk sits right of frame in
three-quarter view, so the sheep and its lamp read in the first second.

## Sound

Layered, spatial and quiet: room tone and HVAC hush, rain on glass at a level set by the weather, a muffled distant
city, the train, the lift chime, the split-flap board's mechanical flutter (only on real changes), real-activity
keyboard foley, server fans in the niche, and mascot vocal tells. Speech is spatialised from the mascot's mouth. The
mixer ducks ambience under speech. Captions cover speech and the key cues.

## How we judge quality early (summary, details in e01s06, e01s07 and e01s20)

- Fixed in-engine shots, each rendered by script at each preset, at night, at day and close up.
- Agent art inspection of each shot set at full resolution against a written checklist, recorded with the image
  hashes it approved and honestly labelled as agent inspection. Ricardo may review later; it is never a gate.
- Motion clips (arrival, approach, blocked wave, typing on real activity, celebration) inspected frame by frame by the
  agent, with a record.
- Audio renders inspected with loudness meters and spectrograms, with a record.
- Terminal legibility measured by OCR on fixed shots plus an agent inspection of the guest-stool close-ups on the
  desktop preset. The headset reading test is kept in archived story e01s21.
- Frame timing measured on the RTX 4090 / i9-14900KF. Delivered VR frame rate over WiVRn is archived with e01s21.
- Gray box captures can test the harness. They never pass an art or experience review.
