"""Time complete compressed frames at the pipe, before WebRTC (macOS only)."""
import json
import os
from pathlib import Path
import statistics
import struct
import subprocess
import sys
import time


def measure(binary, width, fps, rate):
    args = [str(binary), "--worker", "demo", str(width), str(fps), str(rate), "h265"]
    env = dict(os.environ, LIGHTDESK_DEMO="scroll")
    with subprocess.Popen(args, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as worker:
        times = []
        start = None
        try:
            while True:
                size, = struct.unpack("!I", worker.stdout.read(4))
                if not 5 <= size <= 16 * 1024 * 1024 or len(worker.stdout.read(size)) != size:
                    raise RuntimeError("Invalid worker frame")
                now = time.monotonic()
                if start is None:
                    start = now
                if now - start >= 1:
                    times.append(now)
                if now - start >= 6:
                    break
        finally:
            worker.stdin.close()
            worker.wait(timeout=3)
    if worker.returncode:
        raise RuntimeError(f"Encoder exited with {worker.returncode}")
    gaps = [(b - a) * 1000 for a, b in zip(times, times[1:])]
    seconds = times[-1] - times[0]
    return dict(width=width, fps=fps, intervals=len(gaps), seconds=seconds,
                encodedFPS=round(len(gaps) / seconds, 2),
                medianGapMs=round(statistics.median(gaps), 2),
                maxGapMs=round(max(gaps), 2))


if __name__ == "__main__":
    binary = Path(sys.argv[1] if len(sys.argv) > 1 else "target/release/lightdesk").resolve()
    for profile in [(2560, 120, 12), (3840, 60, 24), (5120, 60, 40)]:
        print(json.dumps(measure(binary, *profile)), flush=True)
