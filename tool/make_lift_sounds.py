#!/usr/bin/env python3
"""Makes the chimes of the "nearly at the top" lift warnings (standard library only):

  lift_minute.wav       one bell note: a minute to the top
  lift_half_minute.wav  two quicker, higher notes: half a minute
  lift_silent.wav       half a second of nothing (iOS only: a notification
                        vibrates an iPhone only if it has a sound)

Written to android/app/src/main/res/raw/ (the notification channels' sounds;
kept from the resource shrinker by keep.xml there) and to ios/Runner/ (in the
app bundle, listed in the Xcode project's resources).
"""
import math
import os
import struct
import wave

RATE = 44100
ROOT = os.path.join(os.path.dirname(__file__), '..')
ANDROID = os.path.join(ROOT, 'android', 'app', 'src', 'main', 'res', 'raw')
IOS = os.path.join(ROOT, 'ios', 'Runner')

# A struck bell: the note and a few overtones, the higher the sooner gone.
PARTIALS = [(1.0, 1.0, 5.0), (2.0, 0.45, 8.0), (3.0, 0.2, 12.0), (4.2, 0.1, 18.0)]


def note(samples, at_s, hz, gain=1.0):
    start = int(at_s * RATE)
    for i in range(start, len(samples)):
        t = (i - start) / RATE
        attack = min(1.0, t / 0.004)
        v = sum(a * math.exp(-d * t) * math.sin(2 * math.pi * hz * k * t) for k, a, d in PARTIALS)
        samples[i] += gain * attack * v


def write(name, samples, folders):
    peak = max(1e-9, max(abs(s) for s in samples))
    # The last 50 ms fade to nothing, so the end does not click.
    n = len(samples)
    fade = int(0.05 * RATE)
    data = b''.join(
        struct.pack('<h', int(round(0.8 * 32767 * s / peak * min(1.0, (n - 1 - i) / fade))))
        for i, s in enumerate(samples))
    for folder in folders:
        with wave.open(os.path.join(folder, name), 'wb') as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(RATE)
            w.writeframes(data)


def main():
    minute = [0.0] * int(1.3 * RATE)
    note(minute, 0.02, 880.0)  # A5
    write('lift_minute.wav', minute, [ANDROID, IOS])

    half = [0.0] * int(1.3 * RATE)
    note(half, 0.02, 1318.51)  # E6
    note(half, 0.30, 1318.51)
    write('lift_half_minute.wav', half, [ANDROID, IOS])

    write('lift_silent.wav', [0.0] * int(0.5 * RATE), [IOS])


if __name__ == '__main__':
    main()
