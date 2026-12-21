"""Ubuntu capture worker. Loaded from the Rust binary with python3 -I."""
import json
import os
import signal
import struct
import sys
import threading

# Linux evdev codes. X11's evdev driver offsets these by 8.
KEYS = {}
for first, names in [
    (1, "Escape Digit1 Digit2 Digit3 Digit4 Digit5 Digit6 Digit7 Digit8 Digit9 Digit0 Minus Equal Backspace Tab"),
    (16, "KeyQ KeyW KeyE KeyR KeyT KeyY KeyU KeyI KeyO KeyP BracketLeft BracketRight Enter ControlLeft"),
    (30, "KeyA KeyS KeyD KeyF KeyG KeyH KeyJ KeyK KeyL Semicolon Quote Backquote ShiftLeft Backslash"),
    (44, "KeyZ KeyX KeyC KeyV KeyB KeyN KeyM Comma Period Slash ShiftRight NumpadMultiply AltLeft Space"),
    (59, "F1 F2 F3 F4 F5 F6 F7 F8 F9 F10"), (87, "F11 F12"),
    (97, "ControlRight"), (100, "AltRight"),
    (102, "Home ArrowUp PageUp ArrowLeft ArrowRight End ArrowDown PageDown Insert Delete"),
    (125, "MetaLeft MetaRight"),
]:
    KEYS.update({name: first + i for i, name in enumerate(names.split())})


def bounded(value, low, high):
    return min(high, max(low, float(value)))


class Controls:
    def __init__(self, display):
        self.display = display
        self.held = set()

    def reset(self):
        for action, code in self.held:
            action(code, False)
        self.held.clear()

    def action(self, fn, code, down):
        if down:
            self.held.add((fn, code))
        elif (fn, code) in self.held:
            self.held.remove((fn, code))
        else:
            return
        fn(code, down)

    def event(self, ev):
        d = self.display
        t = ev["t"]
        if t in ("move", "button", "wheel"):
            x = round((d.width - 1) * bounded(ev["x"], 0, 1))
            y = round((d.height - 1) * bounded(ev["y"], 0, 1))
            d.move(x, y)
        if t == "button" and ev["button"] in (0, 2):
            self.action(d.button, ev["button"], ev["down"])
        elif t == "key" and ev["code"] in KEYS:
            self.action(d.key, KEYS[ev["code"]], ev["down"])
        elif t == "wheel":
            d.wheel(bounded(ev["dx"], -1200, 1200), bounded(ev["dy"], -1200, 1200))
        elif t == "reset":
            self.reset()
        elif t == "text":
            text = ev.get("text")
            if not isinstance(text, str) or not text or "\x00" in text or len(text.encode()) > 4096:
                return False
            self.reset()
            return d.text(text)


class TextPaste:
    """Serialize X11 pastes. Serve UTF-8 until the receiver has read the selection."""
    def __init__(self, conn):
        import gi
        gi.require_version("Gtk", "3.0")
        from gi.repository import Gtk, Gdk, GLib
        self.gtk, self.gdk, self.loop = Gtk, Gdk, GLib
        self.conn = conn
        self.atom = conn.intern_atom("CLIPBOARD")
        self.selection = Gdk.SELECTION_CLIPBOARD
        self.clip = Gtk.Clipboard.get(self.selection)
        self.window = Gtk.Invisible()
        self.window.connect("selection-get", self.provide)
        self.window.connect("selection-clear-event", self.lost)
        self.saved = {}
        self.text = None
        self.consumed = False

    def owns(self):
        return self.gdk.selection_owner_get(self.selection) == self.window.get_window()

    def lost(self, *_):
        if not self.owns():
            self.saved.clear()
        return False

    def provide(self, widget, selection, info, timestamp):
        if self.text is not None:
            selection.set_text(self.text, -1)
            self.consumed = True
        else:
            item = self.saved.get(selection.get_target().name())
            if item:
                selection.set(*item)

    def snapshot(self):
        if self.owns():
            return True
        self.saved.clear()
        owner = self.conn.get_selection_owner(self.atom)
        if not owner:
            return True
        ok, targets = self.clip.wait_for_targets()
        if not ok or len(targets) > 64:
            return False
        # Preserve rich formats too. Never request side-effect targets such as DELETE.
        for atom in targets:
            name = atom.name()
            if name in ("TARGETS", "MULTIPLE", "TIMESTAMP", "SAVE_TARGETS"):
                continue
            if name in ("DELETE", "INSERT_SELECTION", "INSERT_PROPERTY", "INCR",
                        "application/vnd.portal.filetransfer", "application/vnd.portal.files"):
                return False
            item = self.clip.wait_for_contents(atom)
            if not item or item.get_length() < 0:
                continue
            self.saved[name] = (item.get_data_type(), item.get_format(), item.get_data() or b"")
            if sum(len(v[2]) for v in self.saved.values()) > 16 * 1024 * 1024:
                return False
        return bool(self.saved) and owner == self.conn.get_selection_owner(self.atom)

    def offer(self, names):
        self.gtk.selection_clear_targets(self.window, self.selection)
        for name in names:
            atom = self.gdk.Atom.intern(name, False)
            self.gtk.selection_add_target(self.window, self.selection, atom, 0)
        return self.gtk.selection_owner_set(self.window, self.selection, 0)

    def restore(self):
        self.text = None
        if not self.owns():
            self.saved.clear()
        elif not self.saved:
            self.gtk.selection_owner_set(None, self.selection, 0)
        else:
            self.offer(self.saved)
            display = self.window.get_display()
            if display.supports_clipboard_persistence():
                display.store_clipboard(self.window.get_window(), 0, None)

    def send(self, text, chord):
        if not self.snapshot():
            return False
        self.text = text
        self.consumed = False
        if not self.offer(["UTF8_STRING", "text/plain;charset=utf-8", "text/plain", "STRING"]):
            self.text = None
            return False
        try:
            self.gdk.flush()
            if not chord():
                return False
            # Keep GTK responsive to the selection request while holding later
            # input events in order. Never add an Enter, even on a timeout.
            loop = self.loop.MainLoop()
            started = self.loop.get_monotonic_time()

            def ready():
                elapsed = self.loop.get_monotonic_time() - started
                if not self.owns() or elapsed >= 600000 or (self.consumed and elapsed >= 50000):
                    loop.quit()
                    return False
                return True

            self.loop.timeout_add(10, ready)
            loop.run()
            return self.consumed
        finally:
            self.restore()


class X11:
    def __init__(self, control):
        from Xlib.display import Display
        from Xlib.ext.xtest import fake_input
        from Xlib import X
        self.x = X
        self.conn = Display()
        self.fake = fake_input
        self.width, self.height = self.conn.screen().width_in_pixels, self.conn.screen().height_in_pixels
        self.source = "ximagesrc use-damage=false show-pointer=" + ("false" if control else "true")
        self.scroll = [0, 0]

    def text(self, value):
        focus = self.conn.get_input_focus().focus
        if not hasattr(focus, "get_wm_class"):
            return False
        if not hasattr(self, "paste"):
            self.paste = TextPaste(self.conn)
        name = " ".join(focus.get_wm_class() or ()).lower()
        terminal = any(x in name for x in ("terminal", "konsole", "tilix", "alacritty", "kitty", "terminator"))

        def chord():
            if self.conn.get_input_focus().focus != focus:
                return False
            self.key(29, True)
            if terminal:
                self.key(42, True)
            self.key(47, True)
            self.key(47, False)
            if terminal:
                self.key(42, False)
            self.key(29, False)
            return True

        return self.paste.send(value, chord)

    def emit(self, *args, **kwargs):
        self.fake(self.conn, *args, **kwargs)
        self.conn.flush()

    def key(self, code, down):
        self.emit(self.x.KeyPress if down else self.x.KeyRelease, code + 8)

    def move(self, x, y):
        self.emit(self.x.MotionNotify, x=x, y=y)

    def button(self, code, down):
        self.emit(self.x.ButtonPress if down else self.x.ButtonRelease, 1 + code)

    def wheel(self, dx, dy):
        for i, delta in enumerate((dy, dx)):
            self.scroll[i] += delta
            while abs(self.scroll[i]) >= 50:
                sign = 1 if self.scroll[i] > 0 else -1
                btn = (4 if sign > 0 else 3) + i * 2
                self.button(btn, True)
                self.button(btn, False)
                self.scroll[i] -= sign * 50


class Wayland:
    def __init__(self, control):
        import dbus
        from dbus.mainloop.glib import DBusGMainLoop
        from gi.repository import GLib
        DBusGMainLoop(set_as_default=True)
        self.bus = bus = dbus.SessionBus()
        portal = bus.get_object("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop")
        cast = dbus.Interface(portal, "org.freedesktop.portal.ScreenCast")
        self.remote = dbus.Interface(portal, "org.freedesktop.portal.RemoteDesktop")
        api = self.remote if control else cast

        def request(method, *args):
            result = {}
            loop = GLib.MainLoop()
            def received(status, data):
                if status == 0:
                    result["data"] = data
                loop.quit()
            path = method(*args)
            match = bus.add_signal_receiver(received, "Response", "org.freedesktop.portal.Request",
                                            bus_name="org.freedesktop.portal.Desktop", path=path)
            loop.run()
            match.remove()
            if "data" not in result:
                raise SystemExit("Portal request denied")
            return result["data"]

        handle = request(api.CreateSession, {"session_handle_token": "ld" + str(os.getpid())})
        self.session = dbus.ObjectPath(handle["session_handle"])
        if control:
            request(api.SelectDevices, self.session, {"types": dbus.UInt32(3)})
        request(cast.SelectSources, self.session, {"types": dbus.UInt32(1),
                "cursor_mode": dbus.UInt32(1 if control else 2)})
        granted = request(api.Start, self.session, "", {})
        if control and int(granted.get("devices", 0)) & 3 != 3:
            raise SystemExit("Pointer and keyboard access required")
        self.node, props = granted["streams"][0]
        self.width, self.height = props.get("logical_size") or props.get("size") or (1920, 1080)
        self.fd = cast.OpenPipeWireRemote(self.session, {}).take()
        target = ("target-object=" + str(int(props["pipewire-serial"]))) if "pipewire-serial" in props else ("path=" + str(int(self.node)))
        self.source = f"pipewiresrc fd={self.fd} {target} do-timestamp=true"

    def key(self, code, down):
        self.remote.NotifyKeyboardKeycode(self.session, {}, code, int(down))

    def text(self, value):
        # Never turn control characters into terminal commands.
        if any(ord(c) < 32 or 127 <= ord(c) < 160 for c in value):
            return False
        for char in value:
            code = ord(char)
            sym = code if code <= 255 else 0x01000000 | code
            for state in (1, 0):
                self.remote.NotifyKeyboardKeysym(self.session, {}, sym, state)
        return True

    def move(self, x, y):
        self.remote.NotifyPointerMotionAbsolute(self.session, {}, self.node, float(x), float(y))

    def button(self, code, down):
        self.remote.NotifyPointerButton(self.session, {}, 272 if code == 0 else 273, int(down))

    def wheel(self, dx, dy):
        self.remote.NotifyPointerAxis(self.session, {}, dx, dy)


def build_pipeline(display, width, fps, mbps, encoder="x264"):
    # Hardware support depends on the installed driver and GStreamer build.
    # Only predefined elements can be selected, never an arbitrary pipeline.
    codecs = {
        "x264": f"x264enc tune=zerolatency speed-preset=ultrafast key-int-max={fps*2} bframes=0 byte-stream=true",
        "va": f"vah264enc b-frames=0 key-int-max={fps*2} rate-control=cbr",
        "nv": f"nvh264enc bframes=0 gop-size={fps*2} zerolatency=true",
    }
    if encoder not in codecs:
        raise SystemExit("LIGHTDESK_ENCODER must be x264, va or nv")
    fmt = "I420" if encoder == "x264" else "NV12"
    parser = "" if encoder == "x264" else "h264parse config-interval=-1 ! "
    scale = min(1, width / max(display.width, display.height))
    w, h = [max(2, int(n * scale) & ~1) for n in (display.width, display.height)]
    return (
        f"{display.source} ! queue max-size-buffers=1 leaky=downstream ! "
        f"videorate drop-only=true max-rate={fps} ! videoscale ! videoconvert ! "
        f"video/x-raw,width={w},height={h},format={fmt},pixel-aspect-ratio=1/1 ! "
        f"{codecs[encoder]} name=encoder bitrate={mbps*1000} ! {parser}"
        "video/x-h264,profile=constrained-baseline,stream-format=byte-stream,alignment=au ! "
        "appsink name=out emit-signals=true sync=false max-buffers=1"
    )


def main():
    # The user-local launcher can supply the packaged Xlib module. Keep -I
    # and prefer system packages over the private fallback.
    extra = os.environ.get("LIGHTDESK_PYTHON")
    if extra and os.path.isabs(extra):
        sys.path.append(extra)
    import gi
    gi.require_version("Gst", "1.0")
    gi.require_version("GstVideo", "1.0")
    from gi.repository import GLib, Gst, GstVideo
    from types import SimpleNamespace
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    Gst.init(None)
    transport, mode, width, fps, mbps, _ = sys.argv[1:]
    control = mode == "control"
    if mode == "demo":
        display = SimpleNamespace(source="videotestsrc is-live=true pattern=ball", width=1280, height=720)
        display.source += f" ! video/x-raw,width=1280,height=720,framerate={int(fps)}/1"
    elif os.environ.get("XDG_SESSION_TYPE") == "wayland" or os.environ.get("WAYLAND_DISPLAY"):
        display = Wayland(control)
    else:
        display = X11(control)
    inputs = Controls(display)
    if isinstance(display, X11):
        display.source += f" ! video/x-raw,framerate={int(fps)}/1"
    encoder = os.environ.get("LIGHTDESK_ENCODER", "x264")
    pipeline = Gst.parse_launch(build_pipeline(display, int(width), int(fps), int(mbps), encoder))
    loop = GLib.MainLoop()
    pending = bytearray()
    output = threading.Lock()
    ssh_text = control and transport == "--ssh-worker" and isinstance(display, X11)

    def packet(data):
        with output:
            sys.stdout.buffer.write(struct.pack("!I", len(data)))
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()

    if ssh_text:
        packet(b"LDtx1")

    def commands(fd, condition):
        chunk = os.read(fd, 16384)
        if not chunk:
            loop.quit()
            return False
        pending.extend(chunk)
        while b"\n" in pending:
            line, _, rest = pending.partition(b"\n")
            pending[:] = rest
            try:
                event = json.loads(line)
                if event["t"] == "refresh":
                    pipeline.get_by_name("encoder").get_static_pad("src").send_event(
                        GstVideo.video_event_new_upstream_force_key_unit(Gst.CLOCK_TIME_NONE, True, 0))
                elif event["t"] == "budget":
                    pipeline.get_by_name("encoder").set_property("bitrate", int(event["mbps"]) * 1000)
                elif control and event["t"] == "text":
                    try:
                        sent = inputs.event(event)
                    except Exception:
                        # A selection owner can vanish or the target window can close.
                        sent = False
                    if ssh_text and not sent:
                        packet(b"LDtx!")
                elif control:
                    inputs.event(event)
            except (KeyError, ValueError, TypeError):
                continue
        return True

    def frame(sink):
        buf = sink.emit("pull-sample").get_buffer()
        size = buf.get_size()
        try:
            packet(buf.extract_dup(0, size))
        except BrokenPipeError:
            loop.quit()
            return Gst.FlowReturn.EOS
        return Gst.FlowReturn.OK

    def message(bus, msg):
        if msg.type == Gst.MessageType.ERROR:
            print(msg.parse_error(), file=sys.stderr)
            loop.quit()
        if msg.type == Gst.MessageType.EOS:
            loop.quit()

    GLib.io_add_watch(0, GLib.IO_IN | GLib.IO_HUP, commands)
    pipeline.get_by_name("out").connect("new-sample", frame)
    bus = pipeline.get_bus()
    bus.add_signal_watch()
    bus.connect("message", message)
    try:
        pipeline.set_state(Gst.State.PLAYING)
        loop.run()
    finally:
        inputs.reset()
        pipeline.set_state(Gst.State.NULL)


if __name__ == "__main__":
    main()
