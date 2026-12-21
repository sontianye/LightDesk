"""Run from the repository with python3 tests/linux.py, optionally under Xvfb."""
import importlib.util
import os
from pathlib import Path
import select
import struct
import subprocess
import sys
import unittest
from types import SimpleNamespace

source = Path(__file__).resolve().parents[1] / "native" / "linux.py"
spec = importlib.util.spec_from_file_location("worker", source)
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)


class InputTest(unittest.TestCase):
    def setUp(self):
        self.events = []
        display = SimpleNamespace(width=1280, height=720)
        for name in ["move", "key", "button", "wheel", "text"]:
            setattr(display, name, lambda *args, name=name: self.events.append((name, *args)))
        self.input = worker.Controls(display)

    def test_release(self):
        self.input.event({"t": "button", "x": 2, "y": -1, "button": 2, "down": True})
        self.input.event({"t": "key", "code": "ShiftLeft", "down": True})
        self.input.event({"t": "key", "code": "Bogus", "down": True})
        self.input.reset()
        self.input.reset()
        self.assertEqual(self.events[:3], [("move", 1279, 0), ("button", 2, True), ("key", 42, True)])
        self.assertCountEqual(self.events[3:], [("key", 42, False), ("button", 2, False)])

    def test_scaling(self):
        display = SimpleNamespace(width=3840, height=2160, source="ximagesrc")
        pipeline = worker.build_pipeline(display, 2560, 60, 8)
        self.assertIn("width=2560,height=1440", pipeline)
        self.assertIn("bitrate=8000", pipeline)

    def test_hardware_profiles(self):
        display = SimpleNamespace(width=1920, height=1080, source="ximagesrc")
        for name in ("nv", "va"):
            pipe = worker.build_pipeline(display, 1920, 60, 12, name)
            self.assertIn("format=NV12", pipe)
            self.assertIn("h264parse config-interval=-1", pipe)
        with self.assertRaises(SystemExit):
            worker.build_pipeline(display, 1920, 60, 12, "unknown")

    def test_text(self):
        phrase = "你好，世界！😃\n" + "中A" * 100
        self.input.event({"t": "text", "text": phrase})
        self.assertEqual(self.events, [("text", phrase)])

    def test_invalid_text_never_injects_keys(self):
        for value in (None, 7, "", "a\0b", "好" * 1366):
            self.input.event({"t": "text", "text": value})
        self.assertEqual(self.events, [])


# Run only on a dedicated virtual display, never an existing desktop.
@unittest.skipUnless(os.getenv("LIGHTDESK_TEST_XVFB") == "1" and os.getenv("DISPLAY") == ":97",
                     "requires an isolated Xvfb :97")
class XvfbTest(unittest.TestCase):
    def test_stream(self):
        with subprocess.Popen([sys.executable, "-I", "-c", source.read_text(), "--worker",
                               "control", "1280", "30", "4", "h264"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0) as child:
            try:
                from Xlib.display import Display
                from Xlib import X
                x = Display()
                root = x.screen().root
                window = root.create_window(0, 0, 640, 480, 0, x.screen().root_depth,
                                            event_mask=X.KeyPressMask | X.ButtonPressMask)
                window.map()
                window.set_input_focus(X.RevertToParent, X.CurrentTime)
                x.sync()
                for index in range(12):
                    self.assertTrue(select.select([child.stdout], [], [], 5)[0], "no video")
                    size, = struct.unpack("!I", child.stdout.read(4))
                    self.assertLess(size, 2**24)
                    data = bytearray()
                    while len(data) < size:
                        part = child.stdout.read(size - len(data))
                        self.assertTrue(part)
                        data.extend(part)
                    self.assertIn(b"\x00\x00\x01", data)
                    if index == 1:
                        child.stdin.write(b'{"t":"move","x":0.25,"y":0.5}\n{"t":"refresh"}\n')
                        child.stdin.write(b'{"t":"budget","mbps":2}\n')
                        child.stdin.write(b'{"t":"button","x":0.25,"y":0.5,"button":0,"down":true}\n')
                        child.stdin.write(b'{"t":"key","code":"KeyA","down":true}\n{"t":"reset"}\n')
                at = root.query_pointer()
                events = [x.next_event() for _ in range(x.pending_events())]
                self.assertIn((X.KeyPress, 38), [(e.type, e.detail) for e in events if e.type in (X.KeyPress, X.ButtonPress)])
                self.assertIn((X.ButtonPress, 1), [(e.type, e.detail) for e in events if e.type in (X.KeyPress, X.ButtonPress)])
                self.assertFalse(at.mask & X.Button1Mask)
                self.assertEqual((at.root_x, at.root_y), (320, 360))
                x.close()
            finally:
                child.stdin.close()
                try:
                    child.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    child.kill()
                    raise
            self.assertEqual(child.returncode, 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
