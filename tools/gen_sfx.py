#!/usr/bin/env python3
"""Synthesize Manafront's sound effects into assets/sfx/*.wav.

Everything is generated from sine/square waves and filtered noise, so there
are no outside assets to license. Re-run after tweaking:
    python3 tools/gen_sfx.py
"""
import os
import wave

import numpy as np

RATE = 44100
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "sfx")
rng = np.random.default_rng(7)


def t_axis(dur):
    return np.arange(int(RATE * dur)) / RATE


def env(n, attack=0.005, decay_pow=2.0):
    """Quick attack, then a curved fade to silence."""
    x = np.linspace(0, 1, n)
    a = np.clip(np.arange(n) / max(int(RATE * attack), 1), 0, 1)
    return a * (1 - x) ** decay_pow


def sweep(f0, f1, dur, shape="sine"):
    """Tone gliding from f0 to f1 Hz (exponential glide)."""
    t = t_axis(dur)
    f = f0 * (f1 / f0) ** (t / dur)
    phase = 2 * np.pi * np.cumsum(f) / RATE
    if shape == "square":
        return np.sign(np.sin(phase)) * 0.6
    if shape == "saw":
        return 2 * ((phase / (2 * np.pi)) % 1) - 1
    return np.sin(phase)


def noise(dur):
    return rng.uniform(-1, 1, int(RATE * dur))


def lowpass(x, cutoff):
    """One-pole low-pass. cutoff may be a number or an array (sweeps)."""
    cutoff = np.broadcast_to(cutoff, x.shape)
    a = 1 - np.exp(-2 * np.pi * cutoff / RATE)
    y = np.zeros_like(x)
    acc = 0.0
    for i in range(len(x)):
        acc += a[i] * (x[i] - acc)
        y[i] = acc
    return y


def highpass(x, cutoff):
    return x - lowpass(x, cutoff)


def tone(freq, dur, attack=0.01, decay_pow=2.0, harmonics=(1.0, 0.3, 0.1)):
    t = t_axis(dur)
    s = sum(a * np.sin(2 * np.pi * freq * (i + 1) * t) for i, a in enumerate(harmonics))
    return s * env(len(t), attack, decay_pow)


def seq(*parts):
    """Place (start_seconds, samples) parts on one timeline."""
    end = max(int(start * RATE) + len(p) for start, p in parts)
    out = np.zeros(end)
    for start, p in parts:
        i = int(start * RATE)
        out[i:i + len(p)] += p
    return out


def mix(*parts):
    return seq(*[(0.0, p) for p in parts])


def save(name, x, gain=0.8):
    x = x / (np.max(np.abs(x)) + 1e-9) * gain
    data = (np.clip(x, -1, 1) * 32767).astype(np.int16)
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(data.tobytes())


def boom(dur, cutoff_start=3000, cutoff_end=150, low=55):
    n = int(RATE * dur)
    cut = np.geomspace(cutoff_start, cutoff_end, n)
    body = lowpass(noise(dur), cut) * env(n, 0.002, 2.5)
    thump = sweep(low * 2, low, dur) * env(n, 0.002, 3.0)
    return body * 1.5 + thump


SOUNDS = {
    # Weapons
    "shot_rifle": lambda: mix(sweep(1400, 350, 0.09, "square") * env(int(RATE * .09), .001, 2) * .6,
                              highpass(noise(0.03), 2000) * env(int(RATE * .03), .001, 2) * .5),
    "shot_shotgun": lambda: boom(0.35, 5000, 200, 70),
    "shot_pistol": lambda: mix(sweep(1100, 280, 0.12) * env(int(RATE * .12), .001, 2.5),
                               lowpass(noise(0.05), 3000) * env(int(RATE * .05), .001, 2) * .6),
    "minion_shot": lambda: sweep(700, 300, 0.07, "square") * env(int(RATE * .07), .001, 2) * .5,
    "tower_shot": lambda: mix(sweep(320, 70, 0.3, "saw") * env(int(RATE * .3), .002, 1.5),
                              boom(0.3, 1500, 100, 50) * .5),
    # Tower laser hum, 1 s seamless loop: every part repeats a whole number of
    # times per second so the loop point doesn't click.
    "laser_loop": lambda: (sweep(110, 110, 1.0, "saw") * .4 + np.sin(2 * np.pi * 220 * t_axis(1.0)) * .3
                           + np.sin(2 * np.pi * 663 * t_axis(1.0)) * .15)
                          * (0.75 + 0.25 * np.sin(2 * np.pi * 9 * t_axis(1.0))),
    "reload": lambda: seq((0.0, highpass(noise(0.03), 1500) * env(int(RATE * .03), .001, 3)),
                          (0.25, highpass(noise(0.03), 900) * env(int(RATE * .03), .001, 3)),
                          (0.42, tone(1600, 0.06, .001, 4, (1, .2)) * .6)),
    "empty": lambda: highpass(noise(0.025), 2500) * env(int(RATE * .025), .001, 3),
    "whizz": lambda: lowpass(noise(0.22), np.geomspace(6000, 900, int(RATE * .22)))
                     * np.sin(np.linspace(0, np.pi, int(RATE * .22))) ** 2
                     + sweep(2400, 900, 0.22) * np.sin(np.linspace(0, np.pi, int(RATE * .22))) ** 2 * .25,
    # Feedback
    # Hit (you hit someone): a punchy body impact. Fast low "thump" with a
    # crunchy crack on top. No ringing notes.
    "hit": lambda: mix(sweep(260, 90, 0.07) * env(int(RATE * .07), .0005, 2.5) * 1.1,
                       highpass(lowpass(noise(0.045), 4500), 700) * env(int(RATE * .045), .0005, 3) * .9),
    # Kill: a heavier, longer impact - deeper thump, bigger crunch, a second
    # hit right after, and a short rumble.
    "kill": lambda: seq((0.0, mix(sweep(200, 55, 0.22) * env(int(RATE * .22), .0005, 2) * 1.2,
                                  highpass(lowpass(noise(0.09), 5000), 500) * env(int(RATE * .09), .0005, 2.5))),
                        (0.07, mix(sweep(150, 50, 0.25) * env(int(RATE * .25), .0005, 2) * .9,
                                   highpass(lowpass(noise(0.12), 2500), 300) * env(int(RATE * .12), .0005, 2) * .7)),
                        (0.12, lowpass(noise(0.35), 600) * env(int(RATE * .35), .01, 2) * .6)),
    # Hurt (you got hit): a sharp sizzling zap plus a dull smack - sounds
    # different from your own hit sound so you notice it.
    "hurt": lambda: mix(highpass(noise(0.12), 2500) * env(int(RATE * .12), .0005, 2) * .7,
                        sweep(1800, 400, 0.1, "saw") * env(int(RATE * .1), .0005, 2.5) * .35,
                        lowpass(noise(0.1), 400) * env(int(RATE * .1), .0005, 2.5) * .9),
    "death": lambda: mix(sweep(500, 70, 0.6, "saw") * env(int(RATE * .6), .005, 1.5) * .6,
                         lowpass(noise(0.4), 1200) * env(int(RATE * .4), .002, 2) * .5),
    "respawn": lambda: mix(sweep(300, 1000, 0.45) * env(int(RATE * .45), .1, 1),
                           sweep(450, 1500, 0.45) * env(int(RATE * .45), .1, 1) * .5),
    "ult_ready": lambda: seq((0.0, tone(659, 0.6, .005, 1.5)), (0.1, tone(880, 0.6, .005, 1.5)),
                             (0.2, tone(1319, 0.8, .005, 1.5))),
    # Movement
    "jump": lambda: lowpass(noise(0.16), np.geomspace(400, 2500, int(RATE * .16))) * env(int(RATE * .16), .01, 1.5) * .7,
    "land": lambda: mix(lowpass(noise(0.1), 500) * env(int(RATE * .1), .001, 3),
                        sweep(120, 60, 0.1) * env(int(RATE * .1), .001, 3)),
    "step": lambda: lowpass(noise(0.05), 700) * env(int(RATE * .05), .001, 3),
    # Abilities
    "dash": lambda: lowpass(noise(0.32), np.geomspace(500, 5000, int(RATE * .32))) * np.sin(np.linspace(0, np.pi, int(RATE * .32))),
    "leap": lambda: mix(boom(0.4, 2500, 150, 60) * .8,
                        lowpass(noise(0.5), np.geomspace(800, 4000, int(RATE * .5))) * np.sin(np.linspace(0, np.pi, int(RATE * .5))) * .5),
    "overcharge": lambda: sweep(200, 900, 0.5, "square") * env(int(RATE * .5), .05, 1) * .5,
    "fortify": lambda: mix(*[tone(f, 0.9, .001, 2.5, (1,)) * a for f, a in ((310, 1), (797, .6), (1240, .4), (1980, .25))]),
    "heal": lambda: seq((0.0, tone(523, 0.5, .04, 1.5)), (0.08, tone(659, 0.5, .04, 1.5)),
                        (0.16, tone(784, 0.7, .04, 1.5)), (0.24, tone(1047, 0.7, .04, 1.5) * .6)),
    "haste": lambda: seq(*[(i * 0.045, tone(440 * 2 ** (i / 4), 0.18, .005, 2)) for i in range(8)]),
    "nova": lambda: mix(boom(0.9, 6000, 120, 45) * 1.2, sweep(1500, 200, 0.5, "saw") * env(int(RATE * .5), .002, 2) * .3),
    # Objectives / match
    "capture": lambda: seq((0.0, tone(523, 0.2, .005, 1.5)), (0.15, tone(659, 0.2, .005, 1.5)),
                           (0.3, tone(784, 0.6, .005, 1.2))),
    "flag_take": lambda: seq((0.0, tone(587, 0.15, .005)), (0.12, tone(880, 0.35, .005))),
    "flag_drop": lambda: seq((0.0, tone(880, 0.15, .005)), (0.12, tone(587, 0.35, .005))),
    "flag_return": lambda: seq((0.0, tone(784, 0.25, .005)), (0.1, tone(784, 0.4, .005) * .7)),
    "flag_capture": lambda: seq((0.0, tone(523, 0.15, .005)), (0.12, tone(659, 0.15, .005)),
                                (0.24, tone(784, 0.15, .005)), (0.36, tone(1047, 0.8, .005, 1.2))),
    "destroyed": lambda: mix(boom(1.4, 4000, 60, 40) * 1.3, boom(0.8, 2000, 100, 70) * .6),
    "countdown": lambda: tone(988, 0.12, .002, 2.5, (1, .4)),
    "match_start": lambda: seq((0.0, tone(392, 0.25, .01, 1, (1, .5, .3))), (0.3, tone(392, 0.25, .01, 1, (1, .5, .3))),
                               (0.6, tone(784, 0.7, .01, 1.2, (1, .5, .3)))),
    # Palisade: hologram barrier and heavy cannon.
    "shield_up": lambda: mix(sweep(180, 520, 0.3, "saw") * env(int(RATE * .3), .03, 1.2) * .35,
                             lowpass(noise(0.3), 1800) * env(int(RATE * .3), .05, 1.5) * .3),
    "shield_hit": lambda: mix(highpass(noise(0.06), 3000) * env(int(RATE * .06), .0005, 3) * .5,
                              sweep(900, 600, 0.08) * env(int(RATE * .08), .0005, 2.5) * .4),
    "shield_break": lambda: mix(highpass(noise(0.7), 1200) * env(int(RATE * .7), .001, 1.8) * .7,
                                sweep(700, 90, 0.6, "saw") * env(int(RATE * .6), .002, 1.5) * .5),
    "shot_cannon": lambda: mix(boom(0.5, 3500, 100, 50) * 1.1,
                               sweep(500, 120, 0.2, "square") * env(int(RATE * .2), .001, 2) * .3),
    "match_end": lambda: mix(tone(523, 1.5, .02, 1.5), tone(659, 1.5, .02, 1.5), tone(784, 1.5, .02, 1.5)),
}

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for name, make in SOUNDS.items():
        save(name, make())
    print("wrote %d sounds to %s" % (len(SOUNDS), os.path.normpath(OUT)))
