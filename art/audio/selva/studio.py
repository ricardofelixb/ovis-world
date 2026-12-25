"""Selva rainforest pavilion. Frequencies in Hz, time in seconds, mono throughout."""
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
    """Place distant canopy reflections behind a call without clipping its tail."""
    tail = round((max(d for d, _ in echoes) if echoes else 0) * RATE)
    wet = np.zeros(len(sound) + tail)
    wet[:len(sound)] = sound
    for delay, gain in echoes:
        n = round(delay * RATE)
        wet[n:n+len(sound)] += gain * sound
    return wet


def waterfall() -> Sound:
    rng = np.random.default_rng(5101)
    t = clock(29)
    turn = TAU * t / 29
    # Warm distant plunge pool and layered water curtains rolled off well below hiss.
    basin = colored(rng, t, 55, 190, 1.5) * (1 + .08 * np.sin(2 * turn + .4) + .04 * np.sin(5 * turn + 1.9))
    curtain = colored(rng, t, 150, 620, 1.2) * (1 + .11 * np.sin(3 * turn + 1.1) + .05 * np.sin(7 * turn + 2.6))
    ribbon_low = band(rng, t, 360, 155) * (1 + .14 * np.sin(4 * turn + .2) + .06 * np.sin(9 * turn + 1.5))
    ribbon_mid = band(rng, t, 820, 320) * (1 + .12 * np.sin(5 * turn + 2.4) + .05 * np.sin(11 * turn + .8))
    ribbon_hi = band(rng, t, 1480, 480) * (1 + .10 * np.sin(3 * turn + 4.1) + .05 * np.sin(8 * turn + 3.2))
    mist = colored(rng, t, 800, 2300, 1.1) * (1 + .09 * np.sin(2 * turn + 3.7))
    return .38 * basin + .66 * curtain + .42 * ribbon_low + .36 * ribbon_mid + .22 * ribbon_hi + .18 * mist


def river() -> Sound:
    rng = np.random.default_rng(5102)
    t = clock(31)
    turn = TAU * t / 31
    x = .28 * colored(rng, t, 85, 260, 1.4) * (1 + .11 * np.sin(2 * turn + .5) + .05 * np.sin(5 * turn + 2.1))
    x += .54 * colored(rng, t, 210, 820, 1.15) * (1 + .13 * np.sin(3 * turn + 1.8) + .07 * np.sin(7 * turn + .4))
    x += .32 * colored(rng, t, 620, 1950, 1.05) * (1 + .15 * np.sin(4 * turn + 3.3) + .06 * np.sin(9 * turn + 1.2))
    # Soft wavelets lapping gently against damp wooden stilts.
    at = .4
    while at < 30.6:
        dur = rng.uniform(.38, .66)
        u = clock(dur)
        wash = band(rng, u, rng.uniform(360, 620), 190) * swell(u, dur * .28, dur * .62)
        stilt = modes(u, rng.uniform(148, 210), .038, [(1, 1, 1), (1.88, .38, .52)], .014)
        stilt *= swell(u, .02, dur * .65)
        place(x, at, rng.uniform(.26, .42) * (wash + .26 * stilt))
        at += rng.uniform(.95, 1.55)
    # Gentle Minnaert surface bubbles rising subtly in pitch inside the eddies.
    u = clock(.095)
    for _ in range(165):
        at = rng.uniform(0, 31)
        for j in range(1 + int(rng.random() < .35)):
            hz = rng.uniform(360, 920)
            chirp = np.sin(TAU * hz * u * (1 + rng.uniform(2.2, 4.8) * u))
            env = np.exp(-u / rng.uniform(.011, .024)) * (1 - np.exp(-u / .0045))
            place(x, at + j * rng.uniform(.028, .062), rng.uniform(.09, .21) * chirp * env)
    return x


def bird_whistle(hz: float, dur: float, bend: float, vibrato: float = 5.5) -> Sound:
    u = clock(dur)
    inst = hz * (1 + bend * (u / dur) ** 1.3 + .004 * np.sin(TAU * vibrato * u))
    phase = TAU * np.cumsum(inst) / RATE
    tone = np.sin(phase) + .11 * np.sin(2 * phase + .4)
    return tone * swell(u, .045, .095)


def bird_motif(notes: Sequence[tuple[float, float, float, float]]) -> Sound:
    span = max(at + dur for at, _, dur, _ in notes) + .04
    x = np.zeros_like(clock(span))
    for at, hz, dur, bend in notes:
        place(x, at, bird_whistle(hz, dur, bend))
    return x


def jungle_day() -> Sound:
    rng = np.random.default_rng(5103)
    t = clock(37)
    turn = TAU * t / 37
    # Warm tropical canopy breeze and broad-leaf rustle.
    x = .26 * colored(rng, t, 85, 250, 1.45) * (1 + .16 * np.sin(turn + .3) + .09 * np.sin(3 * turn + 1.7))
    x += .50 * colored(rng, t, 260, 1250, 1.1) * (1 + .22 * np.sin(2 * turn + 1.1) + .11 * np.sin(5 * turn + 2.9))
    x += .34 * colored(rng, t, 900, 2900, 1.0) * (
        1 + .26 * np.sin(2 * turn + 1.4) + .14 * np.sin(4 * turn + .6) + .08 * np.sin(7 * turn + 3.5))
    # Soft palm-frond rustling bursts.
    for _ in range(14):
        dur = rng.uniform(.65, 1.25)
        u = clock(dur)
        flutter = 1 + .22 * np.sin(TAU * rng.uniform(2.8, 4.6) * u + rng.uniform(0, TAU))
        frond = colored(rng, u, 720, 2350, 1.0) * flutter * swell(u, dur * .35, dur * .45)
        place(x, rng.uniform(0, 37), rng.uniform(.16, .28) * frond)
    # Subtle distant rainforest birds spaced naturally across the 37 s loop.
    echoes = ((.058, .22), (.132, .10))
    calls = [
        (2.4, .21, bird_whistle(1290, .58, -.045, 5.2)),
        (7.9, .19, bird_motif([(0, 1920, .17, .03), (.22, 1610, .23, -.04), (.49, 1440, .26, -.03)])),
        (13.6, .24, bird_motif([(0, 535, .28, .025), (.34, 488, .44, -.04)])),
        (19.2, .20, bird_whistle(1180, .64, -.035, 4.8)),
        (24.7, .18, bird_motif([(0, 1760, .18, .04), (.23, 2040, .20, -.02), (.47, 1560, .28, -.05)])),
        (29.8, .22, bird_motif([(0, 560, .26, .02), (.31, 505, .40, -.035)])),
        (34.2, .19, bird_motif([(0, 1490, .21, -.02), (.27, 1260, .34, -.04)])),
    ]
    for at, gain, call in calls:
        place(x, at, gain * diffuse(call, echoes))
    return x


def tree_frog_pair(f1: float, f2: float) -> Sound:
    """Gentle distant two-syllable neotropical tree-frog call."""
    u1 = clock(.072)
    s1 = (np.sin(TAU * f1 * u1) + .14 * np.sin(2 * TAU * f1 * u1)) * swell(u1, .016, .036)
    u2 = clock(.118)
    inst = f2 * (1 + .13 * (u2 / .118))
    p2 = TAU * np.cumsum(inst) / RATE
    s2 = (np.sin(p2) + .12 * np.sin(2 * p2)) * swell(u2, .018, .055)
    x = np.zeros_like(clock(.30))
    place(x, 0, .72 * s1)
    place(x, .135, s2)
    return x


def tree_frog_low(hz: float) -> Sound:
    """Warm distant low resonant riverbank frog pulse."""
    u = clock(.19)
    trill = .55 + .45 * np.sin(TAU * 23 * u)
    tone = (np.sin(TAU * hz * u) + .26 * np.sin(TAU * hz * 1.98 * u) + .09 * np.sin(TAU * hz * 2.95 * u))
    return tone * trill * swell(u, .028, .075)


def jungle_night() -> Sound:
    rng = np.random.default_rng(5104)
    t = clock(35)
    turn = TAU * t / 35
    # Warm humid night breeze.
    x = .26 * colored(rng, t, 90, 260, 1.45) * (1 + .12 * np.sin(turn + .6) + .06 * np.sin(3 * turn + 2.2))
    x += .42 * colored(rng, t, 240, 1020, 1.15) * (1 + .15 * np.sin(2 * turn + 1.5) + .08 * np.sin(4 * turn + .9))
    x += .22 * colored(rng, t, 800, 2250, 1.05) * (1 + .14 * np.sin(2 * turn + 2.7))
    # Calm periodic tropical cricket chorus in warm mid-high bands.
    for hz_cycles, pulse_cycles, phrase_cycles, phi, gain in (
        (118300, 980, 4, .3, .13),    # ~3380 Hz, ~28 Hz pulse
        (136150, 1190, 3, 2.1, .11),  # ~3890 Hz, ~34 Hz pulse
        (154350, 1365, 5, 4.4, .08),  # ~4410 Hz, ~39 Hz pulse
    ):
        carrier = np.sin(hz_cycles * turn + .4 * np.sin(phrase_cycles * turn))
        halo = .25 * band(rng, t, hz_cycles / 35, 55)
        pulse = (.5 + .5 * np.sin(pulse_cycles * turn + phi)) ** 2
        breath = (.5 + .5 * np.sin(phrase_cycles * turn + phi)) ** 1.4
        x += gain * (carrier + halo) * pulse * (.35 + .65 * breath)
    # Soft individual distant cricket chirp phrases.
    u_chirp = clock(.26)
    for at, hz, gain in ((4.2, 3620, .12), (11.7, 4080, .10), (19.5, 3580, .11), (27.8, 4120, .095)):
        pulses = np.zeros_like(u_chirp)
        for k in range(4):
            up = clock(.024)
            p = np.sin(TAU * hz * up) * swell(up, .006, .010)
            place(pulses, k * .048, p)
        place(x, at, gain * pulses)
    # Gentle distant tree-frog ambience spaced naturally across 35 s.
    echoes = ((.062, .23), (.142, .11))
    frogs = [
        (2.1, .21, tree_frog_pair(910, 1340)),
        (6.4, .20, tree_frog_low(395)),
        (10.8, .19, tree_frog_pair(960, 1410)),
        (15.6, .18, tree_frog_low(430)),
        (18.9, .20, tree_frog_pair(890, 1310)),
        (23.7, .19, tree_frog_low(378)),
        (26.9, .18, tree_frog_pair(940, 1385)),
        (31.8, .20, tree_frog_low(412)),
    ]
    for at, gain, call in frogs:
        place(x, at, gain * diffuse(call, echoes))
    return x


def rain_roof() -> Sound:
    rng = np.random.default_rng(5105)
    t = clock(33)
    turn = TAU * t / 33
    gust = 1 + .14 * np.sin(2 * turn + .4) + .08 * np.sin(5 * turn + 1.8)
    # Warmer, woodier and more resonant than glass rain.
    x = .42 * colored(rng, t, 120, 410, 1.3) + .54 * colored(rng, t, 320, 1120, 1.1)
    x += .26 * colored(rng, t, 880, 2400, 1.05)
    # Soft drumming drops on timber planks and palm thatch, plus heavier canopy drips.
    u = clock(.085)
    for _ in range(2450):
        at = rng.uniform(0, 33)
        size = rng.random() ** 3.5
        if rng.random() < .45:
            # Warm cedar/timber roof board hit.
            hz = rng.normal(245, 22) / (1 + .25 * size)
            body = modes(u, hz, .008 + .005 * size,
                         [(1, rng.uniform(.35, .85), 1), (2.14, .36, .52), (3.58, .14, .28)], .0012)
            pat = np.sin(TAU * (rng.uniform(520, 1040) / (1 + .9 * size)) * u * (1 + 10 * u))
            pat *= np.exp(-u / .0028) * (1 - np.exp(-u / .0005))
            drop = (body + .65 * pat) * (.22 + 1.85 * size)
        else:
            # Softer palm-frond / thatch drop.
            hz = rng.normal(330, 36) / (1 + .2 * size)
            body = modes(u, hz, .005 + .003 * size,
                         [(1, .55, 1), (1.76, .28, .48), (2.92, .12, .25)], .0010)
            pat = np.sin(TAU * rng.uniform(680, 1260) * u) * np.exp(-u / .0022) * (1 - np.exp(-u / .0004))
            drop = (body + .55 * pat) * (.20 + 1.55 * size)
        place(x, at, drop)
        if size > .68:
            place(x, at + rng.uniform(.018, .056), .30 * drop)
    return x * gust


def chime() -> Sound:
    # Warm wooden/bamboo marimba arrival phrase: D4 -> F#4 -> A4 with soft yarn mallet.
    rng = np.random.default_rng(5106)
    duration = 2.5
    t = clock(duration)
    x = np.zeros_like(t)
    notes = [(0.0, 293.66, .82), (.26, 369.99, .88), (.55, 440.00, 1.0)]
    for at, hz, gain in notes:
        u = t[:len(t) - round(at * RATE)]
        bar = modes(u, hz, .44, [
            (1.0, 1.0, 1.0),
            (1.0025, .22, .84),
            (2.0, .30, .48),
            (2.76, .11, .16),
            (3.98, .25, .26),
        ], .007)
        mallet = modes(u, hz * .82, .016, [(1, .20, 1), (1.72, .10, .55)], .0012)
        mallet += .07 * band(rng, u, 820, 320) * np.exp(-u / .006) * (1 - np.exp(-u / .0012))
        place(x, at, gain * (bar + mallet))
    return x


def library() -> Iterator[tuple[str, Sound]]:
    yield "selva_waterfall.ogg", waterfall()
    yield "selva_river.ogg", river()
    yield "selva_jungle_day.ogg", jungle_day()
    yield "selva_jungle_night.ogg", jungle_night()
    yield "selva_rain_roof.ogg", rain_roof()
    yield "selva_chime.wav", chime()
