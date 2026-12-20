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
import warnings

import numpy as np

BANDS = 120
RATE = 48000                                  # Windows' usual rate; 44100 is tried next
BLOCK = 1024                                  # ~43 frames a second, like cava's 45
FFT = 4096                                    # the last ~0.1 s: fine enough steps for the bass
LOW, HIGH = 50.0, 10000.0                     # Hz, the bands' range


class Shaper:
    """Turns blocks of samples into levels 0..1, like cava with autosens: the
    loudest band settles near the top whatever the volume, and bars rise at
    once and fall back gently."""

    def __init__(self, rate=RATE):
        edges = np.geomspace(LOW, HIGH, BANDS + 1) * FFT / rate
        self.lo = np.clip(edges[:-1].astype(int), 1, FFT // 2 - 1)
        self.hi = np.maximum(self.lo + 1, edges[1:].astype(int))
        # treble is weaker in music: lift it, as cava's equaliser does
        self.weight = (np.sqrt(edges[:-1] * edges[1:]) * rate / FFT / LOW) ** 0.5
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
    """Listens in a child process: soundcard can crash on Windows (an access
    violation inside it, seen with a wireless headset), and then only the
    child dies; this restarts it."""

    def __init__(self, emit):
        self.emit = emit                      # takes each line; "" when stopped
        self.want = False
        self.proc = None
        self.thread = None

    def set_running(self, on):
        self.want = on
        if not on:
            self.emit("")                     # the rays rest at once
            proc = self.proc
            if proc is not None:
                proc.kill()                   # no listening while nothing plays
        elif self.thread is None or not self.thread.is_alive():
            self.thread = threading.Thread(target=self.run, daemon=True)
            self.thread.start()

    def run(self):
        import multiprocessing as mp
        ctx = mp.get_context("spawn")         # never fork a process with Qt's threads in it
        while self.want:
            inp, out = ctx.Pipe(duplex=False)
            self.proc = ctx.Process(target=child, args=(out,), daemon=True)
            self.proc.start()
            out.close()
            try:
                while True:
                    line = inp.recv()
                    if line.startswith("audio:"):
                        print(line)
                    elif self.want:
                        self.emit(line)
            except (EOFError, OSError):       # the child ended
                pass
            inp.close()
            self.proc.join()
            if self.proc.exitcode == 0:       # it gave up on purpose (no sound system) and said why
                break
            if self.want:
                print("audio: the listener stopped (exit code %s); restarting it" % self.proc.exitcode)
                time.sleep(2)
        self.proc = None


def child(conn):
    """The child process: listens until the parent kills it."""
    Listener(conn.send).run()


class Listener:
    def __init__(self, send):
        self.send = send

    def log(self, msg):
        """Says what the audio does, once per change (in the app's log)."""
        if msg != getattr(self, "said", None):
            self.said = msg
            self.send("audio: " + msg)

    @staticmethod
    def source():
        """The device to listen to, and a key that changes with the output."""
        import soundcard as sc
        if sys.platform == "darwin":
            mic = next((m for m in sc.all_microphones() if "blackhole" in m.name.lower()), None)
            return mic, mic and mic.id
        out = sc.default_speaker()
        # by name: the loopback's id differs from the speaker's on PulseAudio
        return sc.get_microphone(out.name, include_loopback=True), out.id

    def run(self):
        """soundcard sets COM up itself on Windows (doing it first breaks it)."""
        warnings.filterwarnings("ignore", message="data discontinuity")   # harmless, and every block
        if len(sys.argv) < 2:
            sys.argv.append("")               # soundcard names itself from argv[1] after "-c"
        try:
            import soundcard  # noqa: F401
        except Exception as e:
            self.log("can't use the sound system: %r; the rays rest" % e)
            return
        while True:
            try:
                mic, key = self.source()
                if mic is None:
                    self.log("no loopback device (on macOS: install BlackHole); the rays rest")
                    time.sleep(5)
                    continue
                for rate in (RATE, 44100):
                    try:
                        rec = mic.recorder(samplerate=rate, blocksize=BLOCK).__enter__()
                        break
                    except Exception as e:
                        self.log("can't record %s at %d Hz: %r" % (mic.name, rate, e))
                else:
                    time.sleep(5)
                    continue
                self.log("listening to %s at %d Hz" % (mic.name, rate))
                shape = Shaper(rate)
                try:
                    check = time.monotonic() + 5
                    while True:
                        levels = shape(rec.record(numframes=BLOCK))
                        self.send(";".join(str(int(v * 1000)) for v in levels))
                        if time.monotonic() > check:      # another output (headphones plugged in)?
                            check = time.monotonic() + 5
                            if self.source()[1] != key:
                                break
                finally:
                    rec.__exit__(None, None, None)
            except (BrokenPipeError, EOFError, OSError) as e:
                if isinstance(e, (BrokenPipeError, EOFError)):
                    return                    # the app is gone
                self.log("stopped: %r" % e)
                time.sleep(2)
            except Exception as e:            # no sound device, or it went away
                self.log("stopped: %r" % e)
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
