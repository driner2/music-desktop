"""The audio levels the rays and the frame move with, standing in for cava:
what the computer plays (a loopback of the default output), cut into 120
bands from bass to treble, 0..1000, about 43 times a second, as lines like
cava's raw output ("12;340;...").

Windows and Linux (PulseAudio/PipeWire) record their output directly. macOS
can't: it needs a loopback driver such as BlackHole (free), set up as part of
a Multi-Output Device; without one the rays rest.
"""
import sys
import threading
import time

import numpy as np

BANDS = 120
RATE = 44100
BLOCK = 1024                                  # ~43 frames a second, like cava's 45
FFT = 4096                                    # the last ~0.1 s: fine enough steps for the bass
LOW, HIGH = 50.0, 10000.0                     # Hz, the bands' range


class Shaper:
    """Turns blocks of samples into levels 0..1, like cava with autosens: the
    loudest band settles near the top whatever the volume, and bars rise at
    once and fall back gently."""

    def __init__(self):
        edges = np.geomspace(LOW, HIGH, BANDS + 1) * FFT / RATE
        self.lo = np.clip(edges[:-1].astype(int), 1, FFT // 2 - 1)
        self.hi = np.maximum(self.lo + 1, edges[1:].astype(int))
        # treble is weaker in music: lift it, as cava's equaliser does
        self.weight = (np.sqrt(edges[:-1] * edges[1:]) * RATE / FFT / LOW) ** 0.5
        self.window = np.hanning(FFT)
        self.buf = np.zeros(FFT)
        self.sens = 1.0
        self.settled = False
        self.prev = np.zeros(BANDS)

    def __call__(self, samples):
        x = samples.mean(axis=1) if samples.ndim > 1 else samples
        x = x[-FFT:]
        self.buf = np.concatenate((self.buf[len(x):], x))
        mag = np.abs(np.fft.rfft(self.buf * self.window)) / (FFT / 4)
        bands = np.array([mag[a:b].max() for a, b in zip(self.lo, self.hi)]) * self.weight
        v = np.sqrt(bands) * self.sens
        top = v.max()
        if top > 1:                           # too loud: turn down fast
            self.sens /= 1 + (top - 1) * 0.3
            self.settled = True
        elif top > 0.02:                      # quieter: turn up, fast until it first hits the top
            self.sens = min(self.sens * (1.003 if self.settled else 1.1), 100.0)
        v = np.minimum(v, 1.0)
        self.prev = np.maximum(v, self.prev * 0.78)
        return self.prev


class Levels:
    def __init__(self, emit):
        self.emit = emit                      # takes each line; "" when stopped
        self.want = False
        self.thread = None

    def set_running(self, on):
        self.want = on
        if not on:
            self.emit("")                     # the rays rest at once
        elif self.thread is None or not self.thread.is_alive():
            self.thread = threading.Thread(target=self.run, daemon=True)
            self.thread.start()

    @staticmethod
    def source():
        import soundcard as sc
        if sys.platform == "darwin":
            return next((m for m in sc.all_microphones() if "blackhole" in m.name.lower()), None)
        return sc.get_microphone(sc.default_speaker().id, include_loopback=True)

    def run(self):
        if sys.platform == "win32":
            import ctypes
            ctypes.windll.ole32.CoInitializeEx(None, 0)   # soundcard's COM, in this thread
        shape = Shaper()
        while self.want:
            try:
                mic = self.source()
                if mic is None:
                    time.sleep(5)
                    continue
                with mic.recorder(samplerate=RATE, blocksize=BLOCK) as rec:
                    reopen = time.monotonic() + 5
                    while self.want and time.monotonic() < reopen:
                        levels = shape(rec.record(numframes=BLOCK))
                        if self.want:
                            self.emit(";".join(str(int(v * 1000)) for v in levels))
                # every 5 s: follows a change of the output (headphones plugged in)
            except Exception:                 # no sound device, or it went away
                time.sleep(2)


if __name__ == "__main__":                    # self-check: python levels.py
    s = Shaper()
    for i in range(300):                      # 7 s of a quiet 80 Hz hum
        t = (np.arange(BLOCK) + i * BLOCK) / RATE
        out = s(0.05 * np.sin(2 * np.pi * 80 * t))
    assert out.argmax() < 15, out.argmax()    # the bass bands move
    assert 0.8 < out.max() <= 1.0, out.max()  # autosens lifted it near the top
    assert out[60:].max() < 0.3               # the treble stays down
    for _ in range(60):
        out = s(np.zeros(BLOCK))
    assert out.max() < 0.01                   # silence: the bars fall back
    print("levels ok")
