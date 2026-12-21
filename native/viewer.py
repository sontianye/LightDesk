#!/usr/bin/python3 -I
"""Ubuntu native GTK control window. GStreamer owns decoding and presentation."""
import json
from pathlib import Path
import struct
import subprocess
import threading

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("Gst", "1.0")
from gi.repository import Gdk, GLib, Gst, Gtk

Gst.init(None)
QUALITY = [(1920, 60, 8), (2560, 60, 12), (2560, 120, 12), (3840, 60, 24), (5120, 60, 40)]
KEYS = {
    "Return": "Enter", "BackSpace": "Backspace", "space": "Space",
    "Left": "ArrowLeft", "Right": "ArrowRight", "Up": "ArrowUp", "Down": "ArrowDown",
    "Control_L": "ControlLeft", "Control_R": "ControlRight", "Shift_L": "ShiftLeft",
    "Shift_R": "ShiftRight", "Alt_L": "AltLeft", "Alt_R": "AltRight",
    "Super_L": "MetaLeft", "Super_R": "MetaRight", "Page_Up": "PageUp", "Page_Down": "PageDown",
    "comma": "Comma", "period": "Period", "slash": "Slash", "minus": "Minus", "equal": "Equal",
    "semicolon": "Semicolon", "apostrophe": "Quote", "bracketleft": "BracketLeft",
    "bracketright": "BracketRight", "backslash": "Backslash", "grave": "Backquote",
}


def key_code(key):
    if len(key) == 1 and key.isascii():
        if key.isalpha():
            return "Key" + key.upper()
        if key.isdigit():
            return "Digit" + key
    return KEYS.get(key, key)


def packets(pipe):
    while header := pipe.read(5):
        if len(header) != 5:
            raise EOFError("视频头不完整")
        kind, size = struct.unpack(">BI", header)
        if size > 16 << 20:
            raise ValueError("视频帧过大")
        data = pipe.read(size)
        if len(data) != size:
            raise EOFError("视频帧不完整")
        yield kind, data


class Viewer(Gtk.Window):
    def __init__(self):
        super().__init__(title="LightDesk")
        self.set_default_size(1000, 640)
        self.worker = self.pipeline = self.sink = None
        self.control = False
        self.seq = 0
        self.invite = Gtk.Entry(visibility=False, placeholder_text="LD2- 连接码")
        self.quality = Gtk.ComboBoxText()
        for w, f, _ in QUALITY:
            self.quality.append_text(f"{w} × {w * 9 // 16}  ·  {f} FPS")
        self.quality.set_active(1)
        self.hevc = Gtk.CheckButton(label="优先 H.265")
        self.action = Gtk.Button(label="连接")
        self.action.connect("clicked", self.toggle)
        self.invite.connect("activate", self.toggle)
        row = Gtk.Box(spacing=8, margin=10)
        for widget in [self.invite, self.quality, self.hevc, self.action]:
            row.pack_start(widget, widget is self.invite, True, 0)
        self.area = Gtk.EventBox(can_focus=True)
        self.area.set_above_child(True)
        self.area.add_events(Gdk.EventMask.ALL_EVENTS_MASK)
        self.area.connect("event", self.route_event)
        self.connect("focus-out-event", lambda *_: self.send("reset"))
        self.connect("destroy", self.quit)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        box.pack_start(row, False, False, 0)
        box.pack_start(self.area, True, True, 0)
        self.add(box)

    def toggle(self, *_):
        if self.worker:
            self.end(self.worker, "已断开")
            return
        code = self.invite.get_text().strip()
        if len(code) != 47 or not code.startswith("LD2-") or not all(c.isascii() and (c.isalnum() or c in "_-") for c in code):
            self.set_title("LightDesk · 请输入完整的连接码")
            return
        w, f, rate = QUALITY[self.quality.get_active()]
        options = dict(sdp="", width=w, fps=f, mbps=rate, hevc=w == 5120 or self.hevc.get_active())
        binary = Path(__file__).resolve().with_name("lightdesk")
        worker = subprocess.Popen([binary, "--receive"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.worker = worker
        worker.stdin.write((code + "\n" + json.dumps(options) + "\n").encode())
        worker.stdin.flush()
        self.invite.set_text("")
        for field in [self.invite, self.quality, self.hevc]:
            field.set_sensitive(False)
        self.action.set_label("断开")
        self.set_title("LightDesk · 连接中…")
        threading.Thread(target=self.read, args=(worker,), daemon=True).start()
        GLib.timeout_add_seconds(20, self.timeout, worker)

    def timeout(self, worker):
        if self.worker is worker and self.area.get_child() is None:
            self.end(worker, "连接超时")
        return False

    def read(self, worker):
        reason = "连接中断，请检查主机与网络"
        try:
            for kind, data in packets(worker.stdout):
                if self.worker is not worker:
                    return
                if kind == 1:
                    ready = threading.Event()
                    GLib.idle_add(self.setup, worker, json.loads(data), ready)
                    if not ready.wait(5) or self.worker is not worker:
                        return
                    source = self.pipeline.get_by_name("video")
                elif kind == 2:
                    buf = Gst.Buffer.new_wrapped(data)
                    if source.emit("push-buffer", buf) != Gst.FlowReturn.OK:
                        break
        except (ValueError, OSError, EOFError) as exc:
            reason = str(exc)
        finally:
            GLib.idle_add(self.end, worker, reason)

    def setup(self, worker, answer, ready):
        try:
            if self.worker is not worker:
                return
            self.control = answer["mode"] in ("Control", "Demo")
            fmt = "h265" if answer["hevc"] else "h264"
            self.pipeline = Gst.parse_launch(
                "appsrc name=video is-live=true format=time do-timestamp=true block=true max-buffers=2 "
                f"! video/x-{fmt},stream-format=byte-stream,alignment=au ! {fmt}parse ! decodebin "
                "! queue max-size-buffers=1 leaky=downstream ! videoconvert ! gtksink name=screen sync=false"
            )
            self.sink = self.pipeline.get_by_name("screen")
            screen = self.sink.get_property("widget")
            self.area.add(screen)
            screen.show()
            bus = self.pipeline.get_bus()
            bus.add_signal_watch()
            bus.connect("message::error", lambda _, msg: self.end(worker, msg.parse_error()[0].message))
            self.pipeline.set_state(Gst.State.PLAYING)
            self.set_title("LightDesk · " + fmt.upper() + (" · 控制" if self.control else " · 仅查看"))
            self.area.grab_focus()
        except GLib.Error as exc:
            self.end(worker, exc.message)
        finally:
            ready.set()
        return False

    def send(self, kind, **fields):
        if self.worker and self.control:
            self.seq += 1
            msg = dict(t=kind, seq=self.seq, **fields)
            try:
                self.worker.stdin.write((json.dumps(msg, separators=(",", ":")) + "\n").encode())
                self.worker.stdin.flush()
            except BrokenPipeError:
                pass
        return False

    def route_event(self, area, e):
        if not self.sink or not self.control:
            return False
        t = Gdk.EventType
        if e.type in (t.KEY_PRESS, t.KEY_RELEASE):
            keymap = Gdk.Keymap.get_for_display(area.get_display())
            _, key, *_ = keymap.translate_keyboard_state(e.hardware_keycode, Gdk.ModifierType(0), 0)
            self.send("key", code=key_code(Gdk.keyval_name(key) or ""), down=e.type == t.KEY_PRESS)
            return True
        if e.type not in (t.MOTION_NOTIFY, t.BUTTON_PRESS, t.BUTTON_RELEASE, t.SCROLL):
            return False
        caps = self.sink.get_static_pad("sink").get_current_caps()
        if not caps:
            return False
        fmt = caps.get_structure(0)
        w, h = fmt.get_value("width"), fmt.get_value("height")
        a, b = area.get_allocated_width(), area.get_allocated_height()
        scale = min(a / w, b / h)
        x, y = (e.x - a / 2) / (w * scale) + .5, (e.y - b / 2) / (h * scale) + .5
        if e.type != t.BUTTON_RELEASE and not (0 <= x <= 1 and 0 <= y <= 1):
            return False
        if e.type == t.MOTION_NOTIFY:
            self.send("move", x=x, y=y)
        elif e.type == t.SCROLL:
            smooth, dx, dy = e.get_scroll_deltas()
            if not smooth:
                dy = -1 if e.direction == Gdk.ScrollDirection.UP else 1
            self.send("wheel", dx=dx * 48, dy=dy * 48, x=x, y=y)
        elif e.button in (1, 3):
            area.grab_focus()
            self.send("button", button=e.button - 1, down=e.type == t.BUTTON_PRESS, x=x, y=y)
        return True

    def end(self, worker, reason):
        if worker is not self.worker or worker is None:
            return False
        self.send("reset")
        self.worker = None
        self.control = False
        try:
            worker.stdin.close()
        except BrokenPipeError:
            pass
        threading.Thread(target=worker.wait, daemon=True).start()
        if self.pipeline:
            self.pipeline.get_bus().remove_signal_watch()
            self.pipeline.set_state(Gst.State.NULL)
            self.pipeline = self.sink = None
            if self.area.get_child():
                self.area.remove(self.area.get_child())
        self.action.set_label("连接")
        for field in [self.invite, self.quality, self.hevc]:
            field.set_sensitive(True)
        self.set_title("LightDesk · " + reason)
        return False

    def quit(self, *_):
        self.end(self.worker, "")
        Gtk.main_quit()


if __name__ == "__main__":
    window = Viewer()
    window.show_all()
    Gtk.main()
