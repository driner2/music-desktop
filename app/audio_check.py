"""Check of the audio listener: python app/audio_check.py (CI runs it)."""
import os
import signal
import sys
import time

import levels

if __name__ == "__main__":
    n = []
    lv = levels.Levels(n.append)
    lv.set_running(True)
    time.sleep(6)
    print("frames:", len(n))
    if sys.platform != "win32":
        os.kill(lv.proc.pid, signal.SIGSEGV)  # the child crashes; the app must go on
        time.sleep(8)
        assert lv.proc is not None and lv.proc.is_alive(), "not restarted"
    lv.set_running(False)
    time.sleep(1)
    print("audio ok; app alive")
