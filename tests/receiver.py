"""Exercise the native receiver using the built-in Mac demo, without a GUI."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import statistics
import struct
import subprocess
import sys
import threading
import time

binary = str(Path(sys.argv[1] if len(sys.argv) > 1 else "target/debug/lightdesk").resolve())


@contextmanager
def session(width, fps, mbps, hevc=True, scroll=False):
    opts = dict(sdp="", width=width, fps=fps, hevc=hevc, mbps=mbps, scroll=scroll)
    env = dict(os.environ, LIGHTDESK_DEMO="scroll" if scroll else "pointer")
    process = subprocess.Popen([binary, "--receive"], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    timer = threading.Timer(55 if scroll else 15, process.kill)

    def read():
        kind, size = struct.unpack(">BI", process.stdout.read(5))
        data = process.stdout.read(size)
        assert len(data) == size
        return kind, data

    def send(message):
        process.stdin.write((json.dumps(message) + "\n").encode())
        process.stdin.flush()

    timer.start()
    try:
        process.stdin.write(b"\n")  # Empty invitation selects the built-in demo.
        send(opts)
        kind, data = read()
        assert kind == 1
        info = json.loads(data)
        assert info["mode"] == "Demo" and info["hevc"] == hevc
        yield read, send
    finally:
        process.stdin.close()
        process.stdout.close()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            raise
        finally:
            timer.cancel()
    assert process.returncode == 0


def pointer(hevc):
    stream = bytearray()
    with session(1280, 60, 4, hevc) as (read, send):
        # Deliberately move before the first frame, while SCTP channels open.
        send(dict(t="move", x=0.15, y=0.4, seq=1))
        for _ in range(40):
            kind, frame = read()
            assert kind == 2 and frame.startswith(b"\0\0\0\1")
            stream.extend(frame)
    fmt = "hevc" if hevc else "h264"
    pixels = subprocess.check_output([
        "ffmpeg", "-loglevel", "error", "-f", fmt, "-i", "pipe:0",
        "-vf", "crop=2:2:192:288,format=gray", "-f", "rawvideo", "pipe:1",
    ], input=stream, timeout=10)
    assert len(pixels) == 40 * 4 and min(pixels[-4:]) > 100
    print(json.dumps(dict(codec=fmt, decoded=40, pointer=True)), flush=True)


def scrolling(width, fps, rate):
    # Count payloads delivered by WebRTC before reconstruction or display.
    gaps = []
    size = strips = 0
    requested = refreshed = None
    with session(width, fps, rate, scroll=True) as (read, send):
        assert read()[0] == 2
        start = last = time.monotonic()
        while last - start < 30:
            kind, data = read()
            now = time.monotonic()
            gaps.append((now - last) * 1000)
            last = now
            size += len(data)
            if kind == 4:
                strips += 1
                if requested is None and now - start >= 3:
                    send(dict(t="refresh"))
                    requested = now
            else:
                assert kind == 2
                if requested and refreshed is None:
                    refreshed = now - requested
    assert refreshed and refreshed < 2 and strips > 0
    elapsed = last - start
    q = statistics.quantiles(gaps, n=100, method="inclusive")
    print(json.dumps(dict(width=width, fps=fps, seconds=round(elapsed, 3),
                          units=len(gaps), strips=strips, unitsPerSecond=round(len(gaps) / elapsed, 2),
                          payloadMbps=round(size * 8 / elapsed / 1e6, 2), refreshMs=round(refreshed * 1000, 2),
                          p95GapMs=round(q[94], 2), p99GapMs=round(q[98], 2),
                          maxGapMs=round(max(gaps), 2))), flush=True)


if __name__ == "__main__":
    if "--scroll" in sys.argv:
        scrolling(5120, 60, 40)
        scrolling(2560, 120, 12)
    else:
        pointer(False)
        pointer(True)
