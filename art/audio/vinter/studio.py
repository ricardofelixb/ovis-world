"""Vinter alpine snow cabin. Frequencies in Hz, time in seconds, mono throughout."""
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
    """Place distant alpine reflections behind a transient without clipping its tail."""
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


def _wood_snap(rng: Generator, heavy: bool = False) -> Sound:
    """Warm birch/pine wood fiber pop coupled to stone firebox resonance."""
    dur = .056 if heavy else .030
    u = clock(dur)
    hz = rng.uniform(520, 1480) if heavy else rng.uniform(780, 2450)
    tau = rng.uniform(.0022, .0048) if heavy else rng.uniform(.0012, .0030)
    crack = np.sin(TAU * hz * u * (1 - .16 * np.minimum(u / .008, 1.0))) * np.exp(-u / tau)
    splinter = band(rng, u, hz * 1.18, hz * .40) * np.exp(-u / (tau * 1.65))
    body_hz = rng.uniform(145, 250) if heavy else rng.uniform(210, 360)
    body = modes(u, body_hz, .024 if heavy else .013, [
        (1.0, .62 if heavy else .30, 1.0),
        (1.86, .26 if heavy else .14, .58),
        (3.05, .10, .32),
    ], .00045)
    raw = (crack + .68 * splinter) * (1 - np.exp(-u / .00024)) + body
    return np.tanh(1.15 * raw) * swell(u, .00025, .006)


def hearth() -> Sound:
    rng = np.random.default_rng(6101)
    seconds = 29
    t = clock(seconds)
    draft = drift(rng, t, (1, 2, 3, 5), .20)
    flame = drift(rng, t, (3, 7, 11, 17, 23), .28)

    # Warm brick-and-stone firebox draft rumble plus living flame convection.
    x = .46 * colored(rng, t, 38, 145, 1.75) * draft
    x += .22 * band(rng, t, 82, 28) * draft
    x += .50 * colored(rng, t, 145, 480, 1.25) * flame

    # Soft localized flame-lick puffs breathing through the logs.
    for _ in range(26):
        dur = rng.uniform(.36, .96)
        u = clock(dur)
        lick = colored(rng, u, 130, 440, 1.25) * swell(u, dur * .26, dur * .58)
        place(x, rng.uniform(0, seconds), rng.uniform(.20, .42) * lick)

    # Velvety glowing ember bed hiss, kept gentle so wood pops breathe clearly above it.
    x += .22 * colored(rng, t, 460, 1950, 1.15) * (1 + .14 * (flame - 1))
    x += .10 * colored(rng, t, 1450, 3650, 1.28) * (1 + .16 * (draft - 1))

    # Organic hot-spot clusters for varied micro-crackles and ember ticks.
    spots = rng.uniform(0, seconds, size=9)
    for _ in range(290):
        if rng.random() < .40:
            at = (float(rng.choice(spots)) + rng.normal(0, 1.05)) % seconds
        else:
            at = rng.uniform(0, seconds)
        gain = rng.uniform(.42, 1.45) * (rng.random() ** 1.4 + .22)
        place(x, at, gain * _wood_snap(rng, heavy=False))

    # Occasional warm birch/pine snaps with natural splinter doublets.
    for _ in range(44):
        at = rng.uniform(0, seconds)
        gain = rng.uniform(1.45, 2.95)
        place(x, at, gain * _wood_snap(rng, heavy=True))
        if rng.random() < .48:
            place(x, at + rng.uniform(.018, .076), gain * rng.uniform(.36, .62) * _wood_snap(rng, heavy=False))

    # Delicate sap/resin sizzle puffs.
    for _ in range(18):
        dur = rng.uniform(.16, .42)
        u = clock(dur)
        flutter = .66 + .34 * np.sin(TAU * rng.uniform(22, 42) * u + rng.uniform(0, TAU))
        sizzle = band(rng, u, rng.uniform(1420, 2750), 560) * flutter * swell(u, dur * .24, dur * .58)
        place(x, rng.uniform(0, seconds), rng.uniform(.15, .28) * sizzle)

    # Rare warm log settle / ember coal shift.
    for _ in range(4):
        u = clock(.22)
        thud = modes(u, rng.uniform(96, 146), .046, [(1, 1.0, 1.0), (1.74, .42, .55), (2.86, .16, .30)], .003)
        coals = band(rng, u, 420, 185) * swell(u, .022, .14)
        place(x, rng.uniform(0, seconds), rng.uniform(.32, .52) * (thud + .52 * coals))

    x = wrap_reflect(x, ((.0023, .16), (.0058, -.11), (.0114, .072)))
    return soft_limit(x, headroom=7.2)


def wind_calm() -> Sound:
    rng = np.random.default_rng(6102)
    seconds = 31
    t = clock(seconds)
    valley = drift(rng, t, (1, 2, 3), .26)
    canopy = drift(rng, t, (1, 2, 4, 5), .30)
    eave = drift(rng, t, (2, 3, 5, 7), .34)

    # Double-glazed window warmth: muted low air pressure and velvety snow-laden pine sigh.
    x = .40 * colored(rng, t, 54, 215, 1.58) * valley
    x += .56 * colored(rng, t, 210, 820, 1.25) * canopy
    x += .34 * colored(rng, t, 640, 1850, 1.32) * eave

    # Soft aeolian pine-needle air resonances blooming only at gentle breeze crests.
    crest = np.clip((canopy - .80) / .50, 0.0, 1.6) ** 1.7
    high_crest = np.clip((eave - .84) / .48, 0.0, 1.6) ** 1.8
    x += .16 * band(rng, t, 345, 58) * crest
    x += .14 * band(rng, t, 540, 86) * crest
    x += .11 * band(rng, t, 880, 145) * high_crest

    # Slow feathery mountain-breeze swells brushing snow-laden spruce boughs.
    for _ in range(8):
        dur = rng.uniform(2.8, 5.2)
        u = clock(dur)
        bough = colored(rng, u, 320, 1480, 1.28) * swell(u, dur * .42, dur * .52)
        place(x, rng.uniform(0, seconds), rng.uniform(.22, .38) * bough)

    return x


def blizzard() -> Sound:
    rng = np.random.default_rng(6103)
    seconds = 28
    t = clock(seconds)
    gust_low = drift(rng, t, (1, 2, 3, 5), .35)
    gust_mid = drift(rng, t, (2, 3, 5, 7), .40)
    gust_hi = drift(rng, t, (2, 4, 6, 9), .44)

    # Deep muffled alpine snowstorm pressure and wall buffeting.
    x = .58 * colored(rng, t, 34, 155, 1.68) * gust_low
    x += .60 * colored(rng, t, 145, 620, 1.28) * gust_mid
    x += .32 * colored(rng, t, 480, 1480, 1.24) * gust_mid

    # Sweeping storm gusts with subtle muffled roof-gable vortex moan.
    for _ in range(6):
        dur = rng.uniform(3.8, 6.4)
        u = clock(dur)
        vel = swell(u, dur * .35, dur * .56)
        surge = colored(rng, u, 110, 520, 1.35) * vel
        # Breathy, pitch-drifting wind eddy resonance (never siren-like).
        base_hz = rng.uniform(230, 345)
        inst_hz = base_hz * (1 + .15 * vel + .02 * band(rng, u, 3.2, 1.6))
        phase = TAU * np.cumsum(inst_hz) / RATE
        eddy = (np.sin(phase) + .24 * np.sin(2.01 * phase + .4)) * (.55 + .45 * band(rng, u, 9.5, 5.0))
        moan = .13 * eddy * (vel ** 1.9)
        place(x, rng.uniform(0, seconds), rng.uniform(.32, .54) * (surge + moan))

    # Delicate dry snow-crystal veil brushing across double-pane glass during gusts.
    veil = np.clip((gust_hi - .65) / .65, 0.0, 1.6) ** 1.5
    x += .28 * colored(rng, t, 1250, 4100, 1.18) * veil

    # Feather-light powdery snow crystals grazing the windowpane, biased toward gust peaks.
    u_crys = clock(.024)
    for _ in range(820):
        at = rng.uniform(0, seconds)
        local_gust = float(gust_hi[round(at * RATE) % len(t)])
        if local_gust < .82 and rng.random() < .55:
            continue
        dur = rng.uniform(.007, .022)
        n = round(dur * RATE)
        u = u_crys[:n]
        brush = band(rng, u, rng.uniform(1650, 4200), 680) * swell(u, .002, dur * .74)
        pane = modes(u, rng.normal(425, 20), .0042, [(1.0, .20, 1.0), (1.84, .09, .50)], .0006)
        amp = rng.uniform(.11, .30) * (0.65 + 0.55 * max(0.0, local_gust - 0.6))
        place(x, at, amp * (brush + .30 * pane))

    return soft_limit(x, headroom=4.8)


def _ice_glissando(rng: Generator, f_start: float, f_end: float, dur: float, tau: float) -> Sound:
    """Distant frozen-lake dispersive flexural ice wave (ethereal downward harmonic sing)."""
    u = clock(dur)
    inst = f_end + (f_start - f_end) * np.exp(-u / tau)
    phase = TAU * np.cumsum(inst) / RATE
    tone = (
        np.sin(phase)
        + .26 * np.sin(2.01 * phase + .3) * np.exp(-u / (dur * .52))
        + .10 * np.sin(3.04 * phase + 1.1) * np.exp(-u / (dur * .32))
    )
    halo = .18 * band(rng, u, .5 * (f_start + f_end), 190) * np.exp(-u / (dur * .45))
    return (tone + halo) * swell(u, .034, dur * .68)


def _ice_shimmer(hz: float, dur: float) -> Sound:
    """Subtle crystalline frozen-lake thermal tension harmonic bloom."""
    u = clock(dur)
    return modes(u, hz, dur * .42, [
        (1.0, 1.0, 1.0),
        (1.0021, .34, .92),
        (1.998, .32, .66),
        (2.76, .14, .38),
        (3.98, .07, .24),
    ], .032) * swell(u, .028, dur * .55)


def night() -> Sound:
    rng = np.random.default_rng(6104)
    seconds = 27
    t = clock(seconds)
    still = drift(rng, t, (1, 2, 3), .12)
    air = drift(rng, t, (1, 3, 4), .16)

    # Serene arctic night stillness with distant airy mountain valley resonance.
    x = .42 * colored(rng, t, 50, 205, 1.65) * still
    x += .46 * colored(rng, t, 200, 780, 1.38) * air
    x += .26 * colored(rng, t, 680, 2250, 1.32) * still
    x += .11 * band(rng, t, 2450, 720) * air

    # Subtle open-valley mountain air resonance (diffused narrowband air, never a raw tone).
    x += .14 * band(rng, t, 118, 15) * still
    x += .095 * band(rng, t, 178, 22) * air

    # Rare, spacious distant frozen-lake ice song & crystalline harmonics across the valley.
    valley_echoes = ((.082, .32), (.186, .16), (.318, .07))
    events = [
        (3.4, .52, _ice_glissando(rng, 1480, 560, .95, .15)),
        (10.8, .46, _ice_shimmer(987.77, 1.35)),
        (17.9, .48, _ice_glissando(rng, 1220, 480, 1.05, .18)),
        (23.5, .42, _ice_shimmer(739.99, 1.45)),
        (14.6, .28, _ice_shimmer(1479.98, .72)),
    ]
    for at, gain, ev in events:
        place(x, at, gain * diffuse(ev, valley_echoes))

    return x


def _timber_creak(rng: Generator, dur: float, f_body: float, r_start: float, r_end: float) -> Sound:
    """Gentle cedar beam stick-slip settling creak coupled to warm woody modes."""
    u = clock(dur)
    out = np.zeros_like(u)
    slip_u = clock(.075)
    t_pos = .012
    while t_pos < dur - .03:
        frac = t_pos / dur
        rate = r_start + (r_end - r_start) * (frac ** 1.15)
        step = (1.0 / max(rate, 6.0)) * rng.uniform(.86, 1.16)
        hz = f_body * rng.uniform(.97, 1.03)
        wood = modes(slip_u, hz, .021, [
            (1.0, 1.0, 1.0),
            (1.78, .50, .62),
            (2.84, .24, .38),
            (4.12, .09, .20),
        ], .0009)
        rub = .22 * band(rng, slip_u, hz * 2.3, 210) * np.exp(-slip_u / .0055)
        amp = rng.uniform(.65, 1.05)
        place(out, t_pos, amp * (wood + rub))
        t_pos += step
    return np.tanh(.95 * out) * swell(u, dur * .26, dur * .42)


def timber() -> Sound:
    rng = np.random.default_rng(6105)
    seconds = 25
    t = clock(seconds)
    breathe = drift(rng, t, (1, 2, 3), .08)

    # Warm enclosed cedar-cabin room tone with soft architectural wood resonances.
    x = .56 * colored(rng, t, 44, 185, 1.72) * breathe
    x += .44 * colored(rng, t, 165, 540, 1.48) * drift(rng, t, (1, 2, 4), .09)
    x += .15 * colored(rng, t, 500, 1320, 1.50) * breathe
    x += .14 * band(rng, t, 74, 16) + .11 * band(rng, t, 134, 24) + .08 * band(rng, t, 228, 38)

    # Subtle occasional cedar-timber settling creaks.
    creaks = [
        (3.8, .48, _timber_creak(rng, .34, 198, 32, 14)),
        (10.5, .42, _timber_creak(rng, .44, 258, 26, 12)),
        (16.8, .44, _timber_creak(rng, .29, 312, 38, 18)),
        (21.6, .40, _timber_creak(rng, .48, 218, 22, 11)),
    ]
    for at, gain, creak in creaks:
        place(x, at, gain * creak)

    # Two soft thermal wood-joint settling ticks.
    u_tick = clock(.065)
    for at, hz, gain in ((7.3, 268, .32), (19.2, 336, .28)):
        tick = modes(u_tick, hz, .016, [(1.0, 1.0, 1.0), (1.92, .42, .52), (3.18, .15, .28)], .0007)
        place(x, at, gain * tick)

    return wrap_reflect(x, ((.0074, .15), (.0196, -.085), (.0365, .048)))


def chime() -> Sound:
    # Crisp, warm Nordic birch-marimba + crystalline glass-bell lift arrival: E4 -> B4 -> F#5.
    rng = np.random.default_rng(6106)
    duration = 2.4
    t = clock(duration)
    x = np.zeros_like(t)
    notes = [
        (0.00, 329.63, .80, .48),
        (0.24, 493.88, .88, .74),
        (0.52, 739.99, 1.00, 1.05),
    ]
    for at, hz, gain, glass_mix in notes:
        u = t[:len(t) - round(at * RATE)]
        # Warm Nordic wooden marimba bar with soft yarn mallet attack.
        bar = modes(u, hz, .38, [
            (1.0, 1.0, 1.0),
            (1.0022, .20, .82),
            (2.0, .26, .44),
            (2.78, .09, .15),
            (3.99, .24, .24),
        ], .006)
        mallet = modes(u, hz * .78, .015, [(1.0, .18, 1.0), (1.68, .09, .52)], .0014)
        mallet += .045 * band(rng, u, 740, 280) * np.exp(-u / .0055) * (1 - np.exp(-u / .0012))

        # Crystalline alpine glass bell overtone halo with gentle beating winter shimmer.
        bell = modes(u, hz * 2.0, .56, [
            (1.0, .62, 1.0),
            (1.0018, .24, .94),
            (1.50, .08, .54),
            (2.0, .18, .62),
            (2.756, .12, .36),
            (4.06, .04, .18),
        ], .011)
        if hz > 600:
            # Let the top arrival pitch blossom with a pure fundamental crystal cup decay.
            bell += modes(u, hz, .62, [(1.0, .48, 1.0), (1.0016, .18, .95)], .014)
        sparkle = .035 * band(rng, u, 3200, 880) * np.exp(-u / .0042) * (1 - np.exp(-u / .0008))
        place(x, at, gain * (bar + mallet + glass_mix * (bell + sparkle)))
    return x


def library() -> Iterator[tuple[str, Sound]]:
    # Pairwise coprime loop periods (25, 27, 28, 29, 31 s) prevent phase alignment.
    yield "vinter_hearth.ogg", hearth()
    yield "vinter_wind_calm.ogg", wind_calm()
    yield "vinter_blizzard.ogg", blizzard()
    yield "vinter_night.ogg", night()
    yield "vinter_timber.ogg", timber()
    yield "vinter_chime.ogg", chime()
