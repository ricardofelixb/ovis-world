"""Meridian at night. Frequencies in Hz, time in seconds, mono throughout."""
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


def place(track: Sound, at: float, sound: Sound) -> None:
    """Wrap tails across the join, even for drops on the last sample."""
    i = round(at * RATE) % len(track)
    n = min(len(sound), len(track) - i)
    track[i:i+n] += sound[:n]
    track[:len(sound)-n] += sound[n:]


def modes(t: Sound, hz: float, decay: float, partials: Sequence[Triple], attack: float = .0006) -> Sound:
    """Impact response: each mode has its own tuning, strength and damping."""
    x = sum(gain * np.sin(TAU * hz * ratio * t) * np.exp(-t / (decay * sustain))
            for ratio, gain, sustain in partials)
    return x * (1 - np.exp(-t / attack))


def room() -> Sound:
    rng = np.random.default_rng(4101)
    t = clock(24)
    turn = TAU * t / 24
    damper = 1 + .1 * np.sin(turn) + .05 * np.sin(3 * turn + .7)
    duct = band(rng, t, 115, 39) + .46 * band(rng, t, 281, 95)
    grille = .23 * band(rng, t, 620, 293) + .075 * band(rng, t, 1310, 470)
    transformer = .39 * np.sin(TAU * 60 * t) + .16 * np.sin(TAU * 120 * t + .5)
    return transformer + damper * duct + damper**2 * grille


def city() -> Sound:
    rng = np.random.default_rng(4102)
    t = clock(31)
    turn = TAU * t / 31
    x = .68 * band(rng, t, 85, 29) + .32 * band(rng, t, 198, 66)
    # Traffic comes through two gaps in the buildings. Different speeds and
    # phases keep the soft tyre wash from pulsing with the engine swells.
    for lane in (2, 3):
        angle = lane * turn + rng.uniform(0, TAU)
        distance = 1.65 - np.cos(angle + .22 * np.sin(turn))
        x += .31 * band(rng, t, 466, 217) / distance**1.5
        engine = TAU * (89 + 15 * lane) * t - 44 * distance
        x += (.22 * np.sin(engine) + .07 * np.sin(2 * engine)) / distance
    return x + .08 * band(rng, t, 1030, 320)


def servers() -> Sound:
    rng = np.random.default_rng(4103)
    t = clock(25)
    turn = TAU * t / 25
    x = .36 * band(rng, t, 151, 34) + .75 * band(rng, t, 410, 122)
    for cycles, drift in ((863, 1), (876, 3), (1095, 2)):
        rotor = cycles * turn + 1.4 * np.sin(drift * turn + drift)
        blade = 7 * rotor
        grille = band(rng, t, 845 + drift * 140, 390)
        x += .22 * grille * (1 + .13 * np.sin(blade))
        x += (.25 * np.sin(blade) + .055 * np.sin(2 * blade)) * (1 + .21 * np.sin(rotor))
    return x


def rain() -> Sound:
    rng = np.random.default_rng(4104)
    t = clock(32)
    turn = TAU * t / 32
    gust = 1 + .17 * np.sin(2 * turn) + .09 * np.sin(5 * turn + 1.2)
    x = .46 * band(rng, t, 387, 153) + .34 * band(rng, t, 942, 404)
    x += .19 * band(rng, t, 1850, 614) + .085 * band(rng, t, 3140, 751)
    # A film of fine spray, then individual larger beads with a softer
    # satellite impact. Position changes coupling to the pane's fixed modes.
    u = clock(.064)
    for _ in range(3100):
        at = rng.uniform(0, 32)
        size = rng.random() ** 4
        hz = rng.uniform(1140, 2310) / (1 + 1.3 * size)
        crown = np.sin(TAU * hz * u * (1 + 29 * u)) * np.exp(-u / .0016)
        pane = modes(u, rng.normal(413, 7), .006 + .003 * size,
                     [(1, rng.uniform(.1, .55), 1), (1.82, .34, .57), (3.41, .21, .4)])
        drop = (crown * (1 - np.exp(-u / .00022)) + pane) * (.3 + 2.85 * size)
        place(x, at, drop)
        if size > .65:
            place(x, at + rng.uniform(.012, .057), .31 * drop)
    return x * gust


def train() -> Sound:
    rng = np.random.default_rng(4105)
    t = clock(8.4)
    # Retarded time from a moving source bends both motor and rail tones.
    distance = np.hypot(29, 24 * (t - 3.8))
    phase = TAU * 147 * (t - distance / 343)
    motor = .53 * np.sin(phase) + .21 * np.sin(2 * phase) + .09 * np.sin(4.03 * phase)
    wheels = band(rng, t, 107, 37) + .53 * band(rng, t, 288, 91)
    slip = .38 * band(rng, t, 716, 231) + .14 * band(rng, t, 1380, 410)
    u = clock(.21)
    for car in range(6):
        for axle in (0, .087, .51, .597):
            joint = modes(u, rng.normal(122, 3), .034, [(1, 1, 1), (2.69, .55, .58), (5.1, .3, .4)])
            place(wheels, 1.55 + car * .78 + axle, rng.uniform(2, 3) * joint)
    near = 29 / distance
    return np.sin(np.pi * t / 8.4) ** 2 * near * (motor + wheels + near * slip)


def contact(rng: Generator, hz: float, decay: float) -> Sound:
    t = clock(.098)
    shell = modes(t, hz, decay, [(1, 1, 1), (2.36, .67, .72), (4.18, .42, .49), (6.7, .18, .24)])
    rub = band(rng, t, 1740, 803) * np.exp(-t / .0036) * (1 - np.exp(-t / .0004))
    return shell + .45 * rub


def key(index: int) -> Sound:
    rng = np.random.default_rng(4120 + index)
    t = clock(.21)
    hz = (368, 415, 448, 319)[index]
    x = .31 * modes(t, 187, .019, [(1, 1, 1), (2.16, .34, .65)], .002)
    place(x, .001, .45 * contact(rng, 827, .007))
    place(x, rng.uniform(.004, .009), contact(rng, hz, .013))
    release = (.081, .094, .074, .106)[index]
    place(x, release, .59 * contact(rng, hz * 1.55, .011))
    place(x, release + .004, .22 * contact(rng, 963, .009))
    return np.tanh(1.45 * x)


def flap() -> Sound:
    rng = np.random.default_rng(4106)
    x = np.zeros_like(clock(.98))
    at = .003
    for speed in (.085, .071, .059, .053, .049, .048, .05, .053, .061, .077, .095):
        # Pawl, then the loose leaf falling against the stack.
        place(x, at, .48 * contact(rng, rng.normal(784, 32), .006))
        place(x, at + speed * .31, rng.uniform(.68, 1) * contact(rng, rng.normal(402, 16), .012))
        at += speed + rng.uniform(-.002, .002)
    place(x, at, 1.26 * contact(rng, 267, .017))
    place(x, at + .036, .33 * contact(rng, 443, .011))
    return np.tanh(x)


def signal(notes: Sequence[Triple], duration: float, decay: float, glide: float = 0) -> Sound:
    # A family of felt-struck tines. Slightly split unisons drift apart as
    # the short, inharmonic upper modes fall away.
    rng = np.random.default_rng(4107)
    t = clock(duration)
    x = np.zeros_like(t)
    for at, hz, gain in notes:
        u = t[:len(t) - round(at * RATE)]
        bend = u - glide * .031 * (1 - np.exp(-u / .031))
        tine = modes(bend, hz, decay, [(.5, .32, .72), (1, 1, 1), (1.003, .24, .81),
                                      (2.01, .36, .61), (2.76, .23, .28), (4.14, .11, .17)], .008)
        felt = modes(u, 311, .022, [(1, .22, 1), (1.62, .13, .67)], .001)
        felt += .13 * band(rng, u, 870, 400) * np.exp(-u / .007) * (1 - np.exp(-u / .001))
        place(x, at, gain * (tine + felt))
    return x


def library() -> Iterator[tuple[str, Sound]]:
    yield "room_hvac.ogg", room()
    yield "distant_city.ogg", city()
    yield "server_fans.ogg", servers()
    yield "rain_glass.ogg", rain()
    yield "passing_train.wav", train()
    yield "split_flap.wav", flap()
    for i in range(4):
        yield f"key_{i+1}.wav", key(i)
    yield "lift_chime.wav", signal([(0, 659.26, .84), (.46, 493.88, 1)], 2.4, .32)
    yield "attention_bell.wav", signal([(0, 587.33, 1)], 1.85, .35)
    yield "completion_chirp.wav", signal([(0, 739.99, 1), (.108, 987.77, .82)], .66, .092, .073)
