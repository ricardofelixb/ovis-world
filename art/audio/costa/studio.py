"""Costa Mediterranean cliffside villa. Frequencies in Hz, time in seconds, mono throughout."""
from collections.abc import Iterator, Sequence

import numpy as np
from numpy.random import Generator


Sound = np.ndarray
Triple = tuple[float, float, float]
RATE = 48000
TAU = 2 * np.pi


def clock(seconds: float) -> Sound:
    return np.arange(round(seconds * RATE)) / RATE


def band(rng: Generator, t: Sound, center: float, width: float) -> Sound:
    """Unit RMS air or friction, drawn only on whole cycles of this buffer."""
    spectrum = np.zeros(len(t) // 2 + 1, complex)
    bins = min(len(spectrum), 1 + int((center + 4 * width) * len(t) / RATE))
    f = np.arange(1, bins) * RATE / len(t)
    phase = rng.standard_normal(len(f)) + 1j * rng.standard_normal(len(f))
    spectrum[1:bins] = phase * np.exp(-.5 * ((f - center) / width) ** 2)
    x = np.fft.irfft(spectrum, n=len(t))
    return x / x.std()


def colored(rng: Generator, t: Sound, low: float, high: float, slope: float = 1.0) -> Sound:
    """Unit RMS periodic colored noise with smooth Butterworth-like shelving."""
    spectrum = np.zeros(len(t) // 2 + 1, complex)
    bins = min(len(spectrum), 1 + int(min(RATE * .45, high * 4) * len(t) / RATE))
    f = np.arange(1, bins) * RATE / len(t)
    phase = rng.standard_normal(len(f)) + 1j * rng.standard_normal(len(f))
    shape = (f ** (-slope / 2)) / np.sqrt((1 + (low / f) ** 4) * (1 + (f / high) ** 4))
    spectrum[1:bins] = phase * shape
    x = np.fft.irfft(spectrum, n=len(t))
    return x / x.std()


def drift(rng: Generator, t: Sound, cycles: Sequence[int], depth: float) -> Sound:
    """Smooth periodic modulation around 1.0 using whole-cycle harmonics."""
    turn = TAU * t / (len(t) / RATE)
    acc = np.zeros_like(t)
    for k in cycles:
        acc += np.sin(k * turn + rng.uniform(0, TAU)) / np.sqrt(k)
    acc /= max(float(np.max(np.abs(acc))), 1e-12)
    return 1.0 + depth * acc


def place(track: Sound, at: float, sound: Sound) -> None:
    """Wrap tails across the join, even for events near the last sample."""
    i = round(at * RATE) % len(track)
    n = min(len(sound), len(track) - i)
    track[i:i+n] += sound[:n]
    track[:len(sound)-n] += sound[n:]


def modes(t: Sound, hz: float, decay: float, partials: Sequence[Triple], attack: float = .0006) -> Sound:
    """Impact response: each mode has its own tuning, strength and damping."""
    x = sum(gain * np.sin(TAU * hz * ratio * t) * np.exp(-t / (decay * sustain))
            for ratio, gain, sustain in partials)
    return x * (1 - np.exp(-t / attack))


def swell(u: Sound, rise: float, fall: float) -> Sound:
    """Smooth raised-cosine window with independent rise and fall times."""
    env = np.ones_like(u)
    a = min(len(u), max(1, round(rise * RATE)))
    b = min(len(u), max(1, round(fall * RATE)))
    env[:a] *= np.sin(np.linspace(0, np.pi / 2, a)) ** 2
    env[-b:] *= np.sin(np.linspace(np.pi / 2, 0, b)) ** 2
    return env


def diffuse(sound: Sound, echoes: Sequence[tuple[float, float]]) -> Sound:
    """Place distant cliffside reflections behind an event without clipping its tail."""
    tail = round((max(d for d, _ in echoes) if echoes else 0) * RATE)
    wet = np.zeros(len(sound) + tail)
    wet[:len(sound)] = sound
    for delay, gain in echoes:
        n = round(delay * RATE)
        wet[n:n+len(sound)] += gain * sound
    return wet


def wrap_reflect(x: Sound, echoes: Sequence[tuple[float, float]]) -> Sound:
    """Periodic early reflections that preserve seamless loop wrap."""
    wet = x.copy()
    for delay, gain in echoes:
        wet += gain * np.roll(x, round(delay * RATE))
    return wet


def soft_limit(x: Sound, headroom: float = 3.8) -> Sound:
    """Warm analog-like peak rounding that leaves the core waveform linear."""
    scale = headroom * float(x.std())
    if scale <= 0:
        return x
    return scale * np.tanh(x / scale)


def surf() -> Sound:
    """Rhythmic cliffside turquoise cove waves washing against limestone boulders."""
    rng = np.random.default_rng(7201)
    seconds = 31
    t = clock(seconds)
    sea_slow = drift(rng, t, (1, 2, 3), .22)
    cove_wash = drift(rng, t, (2, 3, 5), .24)

    # Warm continuous cove undercurrent and distant open-sea swell below the headland.
    x = .46 * colored(rng, t, 32, 142, 1.72) * sea_slow
    x += .38 * colored(rng, t, 125, 480, 1.45) * cove_wash
    x += .18 * colored(rng, t, 420, 1520, 1.44) * sea_slow

    # Five gentle, naturally staggered turquoise cove wave sets across the 31 s loop.
    wave_centers = (2.1, 8.4, 14.7, 21.0, 27.2)
    for center in wave_centers:
        at = (center + rng.uniform(-.65, .65)) % seconds
        amp = rng.uniform(.76, 1.18)

        # Phase 1: Soft sub-swell surging into submerged limestone boulders.
        dur_sw = rng.uniform(4.6, 6.2)
        u_sw = clock(dur_sw)
        swell_body = colored(rng, u_sw, 36, 195, 1.65) * swell(u_sw, dur_sw * .38, dur_sw * .58)
        place(x, at, amp * .64 * swell_body)

        # Phase 2: Filtered foaming wash cresting gently over rock shelves.
        dur_fm = rng.uniform(3.4, 4.8)
        u_fm = clock(dur_fm)
        foam_mid = colored(rng, u_fm, 240, 1420, 1.20) * swell(u_fm, dur_fm * .24, dur_fm * .70)
        foam_mod = .78 + .22 * band(rng, u_fm, rng.uniform(5.2, 8.0), 2.8)
        foam_air = colored(rng, u_fm, 1050, 3200, 1.32) * foam_mod * swell(u_fm, dur_fm * .20, dur_fm * .74)
        place(x, at + rng.uniform(.55, .90), amp * (.56 * foam_mid + .32 * foam_air))

        # Phase 3: Peaceful water runoff and subtle limestone pebble recede.
        dur_rc = rng.uniform(2.6, 3.8)
        u_rc = clock(dur_rc)
        recede_at = at + rng.uniform(1.35, 1.95)
        runoff = band(rng, u_rc, rng.uniform(1050, 1750), 480) * swell(u_rc, dur_rc * .28, dur_rc * .66)
        place(x, recede_at, amp * .28 * runoff)

        # Delicate rounded limestone pebbles shifting softly in the draining foam.
        u_peb = clock(.022)
        for _ in range(rng.integers(18, 28)):
            p_off = rng.uniform(dur_rc * .18, dur_rc * .78)
            p_dur = rng.uniform(.008, .020)
            u_p = u_peb[:round(p_dur * RATE)]
            grain = band(rng, u_p, rng.uniform(860, 2450), 420) * swell(u_p, .002, p_dur * .74)
            place(x, recede_at + p_off, amp * rng.uniform(.055, .135) * grain)

    # Open limestone cliffside cove acoustic reflections.
    x = wrap_reflect(x, ((.019, .14), (.043, -.085), (.074, .048)))
    x -= float(np.mean(x))
    return soft_limit(x, headroom=5.2)


def breeze() -> Sound:
    """Warm afternoon Mediterranean breeze through Italian cypresses and olive leaves."""
    rng = np.random.default_rng(7202)
    seconds = 29
    t = clock(seconds)
    warmth = drift(rng, t, (1, 2, 3), .26)
    cypress = drift(rng, t, (1, 2, 4, 5), .31)
    olive = drift(rng, t, (2, 3, 5, 7), .34)

    # Sun-warmed coastal airflow with wide, silky bandpass foliage beds (no whistle peaks).
    x = .42 * colored(rng, t, 46, 185, 1.64) * warmth
    x += .54 * colored(rng, t, 180, 760, 1.30) * cypress
    x += .32 * colored(rng, t, 640, 2100, 1.38) * olive

    # Broad, velvety foliage breathing that rises softly on breeze crests.
    crest = np.clip((cypress - .78) / .52, 0.0, 1.6) ** 1.6
    leaf_crest = np.clip((olive - .82) / .50, 0.0, 1.6) ** 1.7
    x += .15 * band(rng, t, 440, 150) * crest
    x += .13 * band(rng, t, 980, 300) * leaf_crest
    x += .085 * band(rng, t, 1820, 520) * leaf_crest

    # Unhurried warm breeze gusts moving through slender cypress needles and silver-olive leaves.
    for _ in range(10):
        dur = rng.uniform(2.6, 4.8)
        u = clock(dur)
        env = swell(u, dur * .40, dur * .54)
        canopy = colored(rng, u, 280, 1520, 1.32) * env
        flutter = .80 + .20 * band(rng, u, rng.uniform(2.8, 5.2), 1.6)
        leaves = colored(rng, u, 960, 2700, 1.44) * flutter * env
        place(x, rng.uniform(0, seconds), rng.uniform(.22, .38) * (canopy + .45 * leaves))

    x -= float(np.mean(x))
    return x


def squall() -> Sound:
    """Gentle coastal rain shower on a limestone terrace with heavier rolling cliff surf."""
    rng = np.random.default_rng(7203)
    seconds = 28
    t = clock(seconds)
    surf_roll = drift(rng, t, (1, 2, 3, 5), .32)
    rain_band = drift(rng, t, (1, 3, 4, 7), .24)
    shower_hi = drift(rng, t, (2, 4, 6, 9), .28)

    # Deeper, fuller coastal cliff surf rolling below the villa during a passing squall.
    x = .60 * colored(rng, t, 30, 152, 1.66) * surf_roll
    x += .46 * colored(rng, t, 138, 540, 1.36) * surf_roll

    # Five heavier rolling cliffside waves under the shower.
    for center in (1.8, 7.4, 13.0, 18.6, 24.1):
        at = (center + rng.uniform(-.55, .55)) % seconds
        dur = rng.uniform(4.2, 5.8)
        u = clock(dur)
        deep = colored(rng, u, 36, 205, 1.60) * swell(u, dur * .32, dur * .62)
        wash = colored(rng, u, 210, 1480, 1.24) * swell(u, dur * .26, dur * .68)
        place(x, at, rng.uniform(.42, .62) * (deep + .62 * wash))

    # Steady warm rain curtain falling across honed limestone flagstones.
    x += .40 * colored(rng, t, 440, 2200, 1.20) * rain_band
    x += .20 * colored(rng, t, 1550, 3900, 1.32) * shower_hi

    # Delicate limestone terrace raindrop patters biased toward passing shower swells.
    u_drop = clock(.020)
    for _ in range(780):
        at = rng.uniform(0, seconds)
        local_rain = float(shower_hi[round(at * RATE) % len(t)])
        if local_rain < .84 and rng.random() < .45:
            continue
        dur = rng.uniform(.006, .018)
        u = u_drop[:round(dur * RATE)]
        splash = band(rng, u, rng.uniform(1350, 3800), 700) * swell(u, .0012, dur * .78)
        stone = modes(u, rng.uniform(540, 1260), .0042, [(1.0, .22, 1.0), (1.92, .09, .48)], .0004)
        amp = rng.uniform(.10, .26) * (.68 + .50 * max(0.0, local_rain - .62))
        place(x, at, amp * (splash + .28 * stone))

    # Occasional gentle terracotta-eave drips plopping into wet stone puddles.
    u_plop = clock(.028)
    for _ in range(26):
        at = rng.uniform(0, seconds)
        f0 = rng.uniform(560, 1080)
        inst = f0 * (1.0 + .40 * (1.0 - np.exp(-u_plop / .007)))
        phase = TAU * np.cumsum(inst) / RATE
        plop = np.sin(phase) * np.exp(-u_plop / .0062) * (1.0 - np.exp(-u_plop / .0008))
        place(x, at, rng.uniform(.09, .19) * plop)

    # Soft limestone loggia overhang reflections.
    x = wrap_reflect(x, ((.0068, .12), (.0172, -.072), (.0335, .042)))
    x -= float(np.mean(x))
    return soft_limit(x, headroom=4.8)


def _cricket_phrase(rng: Generator, hz: float, pulses: int, pulse_dur: float, spacing: float) -> Sound:
    """Soft distant Mediterranean field-cricket chirp phrase with warm natural phrasing."""
    total = pulses * spacing + pulse_dur + .02
    out = np.zeros(round(total * RATE))
    u = clock(pulse_dur)
    env = swell(u, pulse_dur * .28, pulse_dur * .46)
    for k in range(pulses):
        f_pulse = hz * rng.uniform(.995, 1.005)
        sag = 1.0 - .007 * (u / pulse_dur)
        phase = TAU * np.cumsum(f_pulse * sag) / RATE
        tone = np.sin(phase) + .07 * np.sin(2.0 * phase + .3)
        brush = .12 * band(rng, u, f_pulse, 240)
        amp = (.82 + .18 * np.sin(np.pi * (k + .5) / max(pulses, 1))) * rng.uniform(.92, 1.08)
        place(out, .004 + k * spacing + rng.uniform(-.002, .002), amp * (tone + brush) * env)
    return out


def night() -> Sound:
    """Calm starlit Mediterranean night with distant rosemary crickets and hushed cove surf."""
    rng = np.random.default_rng(7204)
    seconds = 27
    t = clock(seconds)
    still = drift(rng, t, (1, 2, 3), .16)
    surf_lull = drift(rng, t, (1, 2, 4), .22)

    # Hushed nocturnal cove swell and warm starlit cliffside air.
    x = .46 * colored(rng, t, 38, 175, 1.72) * surf_lull
    x += .44 * colored(rng, t, 165, 640, 1.44) * still
    x += .22 * colored(rng, t, 560, 1880, 1.42) * still

    # Four very slow, hushed night waves brushing the rocks far below.
    for center in (2.8, 9.5, 16.4, 23.1):
        at = (center + rng.uniform(-.7, .7)) % seconds
        dur = rng.uniform(4.8, 6.4)
        u = clock(dur)
        hush = colored(rng, u, 50, 660, 1.50) * swell(u, dur * .42, dur * .54)
        place(x, at, rng.uniform(.20, .30) * hush)

    # Far-field warm evening cicada shimmer drifting gently through coastal rosemary.
    cicada_env = np.clip((drift(rng, t, (1, 2, 3), .52) - .68) / .84, 0.0, 1.4) ** 1.4
    shimmer_hz = round(16.2 * seconds) / seconds
    shimmer = .74 + .26 * np.sin(TAU * shimmer_hz * t + rng.uniform(0, TAU))
    x += .068 * band(rng, t, 3680, 260) * shimmer * cicada_env

    # Three distant soft Mediterranean cricket voices singing in natural hillside clusters.
    garden_echoes = ((.036, .20), (.088, .09))
    voices = [
        (3120.0, 4, .024, .042, .190, (1.1, 1.85, 2.65, 11.4, 12.18, 12.95, 20.6, 21.38)),
        (3490.0, 3, .022, .039, .155, (5.2, 5.92, 6.68, 15.8, 16.55, 24.4, 25.15)),
        (3840.0, 4, .020, .037, .120, (8.4, 9.18, 18.1, 18.88, 19.64)),
    ]
    for hz, pulses, p_dur, spacing, gain, times in voices:
        for base_at in times:
            at = (base_at + rng.uniform(-.12, .12)) % seconds
            chirp = _cricket_phrase(rng, hz * rng.uniform(.994, 1.006), pulses, p_dur, spacing)
            place(x, at, gain * rng.uniform(.86, 1.14) * diffuse(chirp, garden_echoes))

    x -= float(np.mean(x))
    return x


def _olive_pop(rng: Generator, heavy: bool = False) -> Sound:
    """Dry Mediterranean olive-wood snap coupled to a rounded plaster fireplace cavity."""
    dur = .048 if heavy else .026
    u = clock(dur)
    hz = rng.uniform(620, 1560) if heavy else rng.uniform(900, 2500)
    tau = rng.uniform(.0019, .0042) if heavy else rng.uniform(.0010, .0026)
    crack = np.sin(TAU * hz * u * (1 - .14 * np.minimum(u / .007, 1.0))) * np.exp(-u / tau)
    grain = band(rng, u, hz * 1.16, hz * .36) * np.exp(-u / (tau * 1.55))
    body_hz = rng.uniform(165, 275) if heavy else rng.uniform(230, 385)
    body = modes(u, body_hz, .022 if heavy else .012, [
        (1.0, .58 if heavy else .28, 1.0),
        (1.82, .24 if heavy else .12, .56),
        (2.98, .09, .30),
    ], .0004)
    raw = (crack + .62 * grain) * (1 - np.exp(-u / .00022)) + body
    return np.tanh(1.12 * raw) * swell(u, .00022, .0055)


def hearth() -> Sound:
    """Warm olive-wood crackle inside a rounded lime-plaster coastal fireplace."""
    rng = np.random.default_rng(7205)
    seconds = 25
    t = clock(seconds)
    draft = drift(rng, t, (1, 2, 3, 5), .18)
    flame = drift(rng, t, (2, 5, 9, 14, 19), .24)

    # Rounded plaster chimney-hood warmth and steady living olive-wood flame glow.
    x = .48 * colored(rng, t, 40, 155, 1.74) * draft
    x += .22 * band(rng, t, 94, 30) * draft
    x += .48 * colored(rng, t, 150, 500, 1.28) * flame

    # Soft localized flame-lick puffs rolling gently inside the plaster firebox.
    for _ in range(20):
        dur = rng.uniform(.34, .88)
        u = clock(dur)
        lick = colored(rng, u, 135, 450, 1.28) * swell(u, dur * .26, dur * .58)
        place(x, rng.uniform(0, seconds), rng.uniform(.18, .38) * lick)

    # Comforting glowing olive-ember bed kept mellow so sparse pops stand out cleanly.
    x += .20 * colored(rng, t, 460, 1850, 1.20) * (1 + .12 * (flame - 1))
    x += .085 * colored(rng, t, 1400, 3300, 1.34) * (1 + .14 * (draft - 1))

    # Sparse organic dry-wood ember ticks clustered around glowing hot spots.
    spots = rng.uniform(0, seconds, size=7)
    for _ in range(180):
        if rng.random() < .42:
            at = (float(rng.choice(spots)) + rng.normal(0, .95)) % seconds
        else:
            at = rng.uniform(0, seconds)
        gain = rng.uniform(.42, 1.35) * (rng.random() ** 1.45 + .22)
        place(x, at, gain * _olive_pop(rng, heavy=False))

    # Sparse crisp-warm olive hardwood pops with occasional splinter doublets.
    for _ in range(30):
        at = rng.uniform(0, seconds)
        gain = rng.uniform(1.45, 2.85)
        place(x, at, gain * _olive_pop(rng, heavy=True))
        if rng.random() < .42:
            place(x, at + rng.uniform(.020, .078), gain * rng.uniform(.35, .58) * _olive_pop(rng, heavy=False))

    # Subtle dry-bark sizzle wisps.
    for _ in range(12):
        dur = rng.uniform(.15, .38)
        u = clock(dur)
        flutter = .68 + .32 * np.sin(TAU * rng.uniform(20, 38) * u + rng.uniform(0, TAU))
        sizzle = band(rng, u, rng.uniform(1380, 2550), 520) * flutter * swell(u, dur * .24, dur * .58)
        place(x, rng.uniform(0, seconds), rng.uniform(.13, .24) * sizzle)

    # Rare warm olive-log ember settle.
    for _ in range(3):
        u = clock(.20)
        thud = modes(u, rng.uniform(104, 152), .044, [(1.0, 1.0, 1.0), (1.76, .40, .54), (2.88, .15, .28)], .003)
        coals = band(rng, u, 410, 175) * swell(u, .020, .13)
        place(x, rng.uniform(0, seconds), rng.uniform(.30, .48) * (thud + .48 * coals))

    # Rounded plaster firebox early reflections.
    x = wrap_reflect(x, ((.0019, .18), (.0047, -.12), (.0096, .078)))
    x -= float(np.mean(x))
    return soft_limit(x, headroom=7.0)


def chime() -> Sound:
    """Warm resonant bronze-and-ceramic coastal villa chime: D4 -> A4 -> F#5."""
    rng = np.random.default_rng(7206)
    duration = 2.4
    t = clock(duration)
    x = np.zeros_like(t)
    notes = [
        (0.00, 293.66, .84, .56),
        (0.26, 440.00, .90, .78),
        (0.54, 739.99, 1.00, 1.05),
    ]
    for at, hz, gain, bronze_mix in notes:
        u = t[:len(t) - round(at * RATE)]

        # Warm glazed terracotta-ceramic chime tube with soft earthen clapper strike.
        ceramic = modes(u, hz, .36, [
            (1.0, 1.0, 1.0),
            (1.0020, .22, .84),
            (2.0, .20, .42),
            (2.756, .18, .22),
            (3.96, .08, .14),
        ], .0055)
        clapper = modes(u, hz * .84, .014, [(1.0, .20, 1.0), (1.72, .09, .50)], .0012)
        clapper += .042 * band(rng, u, 820, 290) * np.exp(-u / .0048) * (1 - np.exp(-u / .0010))

        # Sun-warmed cast bronze wind-bell partials with gentle shimmering decay.
        bronze = modes(u, hz * 2.0, .58, [
            (1.0, .58, 1.0),
            (1.0018, .26, .95),
            (1.50, .11, .58),
            (2.00, .17, .60),
            (2.40, .09, .42),
            (2.98, .08, .30),
            (4.02, .035, .16),
        ], .010)
        if hz > 600:
            # Let the top coastal bell note blossom with a pure resonant bronze fundamental.
            bronze += modes(u, hz, .64, [(1.0, .50, 1.0), (1.0016, .20, .94)], .013)
        shimmer = .030 * band(rng, u, 2950, 820) * np.exp(-u / .0040) * (1 - np.exp(-u / .0008))
        place(x, at, gain * (ceramic + clapper + bronze_mix * (bronze + shimmer)))

    x -= float(np.mean(x))
    return x


def library() -> Iterator[tuple[str, Sound]]:
    # Pairwise coprime loop periods (25, 27, 28, 29, 31 s) prevent phase alignment.
    yield "costa_surf.ogg", surf()
    yield "costa_breeze.ogg", breeze()
    yield "costa_squall.ogg", squall()
    yield "costa_night.ogg", night()
    yield "costa_hearth.ogg", hearth()
    yield "costa_chime.ogg", chime()
