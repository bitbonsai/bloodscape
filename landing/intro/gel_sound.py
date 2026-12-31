"""Build the Gel mix from the Tide drop and original synthesized foley."""
from pathlib import Path
import subprocess
import numpy as np

root = Path(__file__).resolve().parents[1]
rate = 48000
rng = np.random.default_rng(413)
duration = 8.5
t = np.arange(round(duration * rate)) / rate
s = np.maximum(0, t - 2.75)


def fade(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


def air(low, high):
    f = np.fft.rfftfreq(len(t), 1 / rate)
    spectrum = np.fft.rfft(rng.standard_normal(len(t)))
    noise = np.fft.irfft(spectrum * np.exp(-(f / high)**2) * (1 - np.exp(-(f / low)**2)))
    return noise / noise.std()


# Keep the original plop; fade out before the old hit.
source = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', root / 'tide.m4a',
                                  '-ac', '1', '-ar', str(rate), '-f', 'f32le', '-'])
bed = np.zeros_like(t)
drop = np.frombuffer(source, '<f4')[:round(2.75 * rate)]
bed[:len(drop)] = drop * fade((2.75 - t[:len(drop)]) / .16)
bed += .058 * air(85, 470) * np.exp(-((t - 2.68) / .145)**2)

# Fast loading transient, followed by a much slower pressure wave. Keep bass mono.
phase = 2 * np.pi * (39 * s + 3.65 * (1 - np.exp(-s / .043)))
body = np.sin(phase) + .38 * np.sin(2 * phase) + .15 * np.sin(3 * phase)
bed += body * fade(s / .005) * (.78 * np.exp(-s / .18) + .48 * np.exp(-s / .83))
bed += fade(s / .002) * (.29 * air(120, 940) * np.exp(-s / .066)
                        + .076 * air(950, 5100) * np.exp(-s / .024))
bed += .15 * air(45, 136) * fade(s / .065) * np.exp(-s / .68)

# A rising cloud of broad resonances, excited by the pressure of the impact.
# Sweep the resonances together, leaving their noise and room reflections diffuse.
curve = fade((t - 3.04) / 2.64)
lift = fade((t - 2.97) / 2.55) * fade((duration - t) / 2.36)
frequency = np.fft.rfftfreq(len(t), 1 / rate)
scan = np.cumsum(.79 + .37 * curve)
assert scan[-1] < len(t)
common = np.fft.rfft(rng.standard_normal(len(t)))


def bloom():
    spectrum = common + .74 * np.fft.rfft(rng.standard_normal(len(t)))
    color = np.zeros_like(frequency)
    for center, width, gain in [(178, 15, .55), (282, 7, 1), (421, 10, .72),
                                (565, 15, .55), (714, 27, .33), (1100, 170, .052)]:
        color += gain * np.exp(-((frequency - center) / width)**2)
    cloud = np.fft.irfft(spectrum * color)
    return np.interp(scan, np.arange(len(t)), cloud / cloud.std())


channels = []
for side in range(2):
    tail = .085 * air(115, 610) * fade(s / .09) * np.exp(-s / .55)
    for delay, gain in [(.048, .11), (.097, .08), (.166, .045)]:
        n = round(rate * (delay + side * .009))
        tail[n:] += gain * bed[:-n] * fade(s[n:] / .055)
    tail += lift * (.092 * bloom() + .007 * curve * air(800, 3600))
    channels.append(np.tanh(bed + tail) * fade((duration - t) / .38))

mix = np.column_stack(channels)
mix *= .8 / np.max(np.abs(mix))
assert mix.shape == (round(duration * rate), 2) and np.isfinite(mix).all()
assert np.std(mix[5*rate:6*rate]) > 4 * np.std(mix[8*rate:])
assert 2.75 <= np.argmax(np.abs(mix[:, 0])) / rate < 2.9
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'f32le', '-ar', str(rate), '-ac', '2',
                '-i', '-', '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', root / 'gel.m4a'],
               input=mix.astype('<f4').tobytes(), check=True)
