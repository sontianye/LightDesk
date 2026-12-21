#!/usr/bin/python3 -I
"""Launch a user-local LightDesk install in the owner's graphical session."""
import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parent
env = os.environ
env["GST_PLUGIN_PATH_1_0"] = str(root / "plugins")
env["GI_TYPELIB_PATH"] = str(root / "typelibs")
env["LIGHTDESK_PYTHON"] = str(root / "python")
env["LIGHTDESK_ENCODER"] = "x264"

# SSH inherits a terminal session. Copy only display settings from this
# user's logged-in desktop. No access-control changes or shell evaluation.
desktop = subprocess.check_output(["/usr/bin/systemctl", "--user", "show-environment"], text=True)
for line in desktop.splitlines():
    key, sep, value = line.partition("=")
    if sep and key in {"DISPLAY", "XAUTHORITY", "WAYLAND_DISPLAY", "XDG_SESSION_TYPE"}:
        env[key] = value

args = sys.argv[1:]
if Path(sys.argv[0]).name == "lightdesk-session":
    if len(args) != 4 or args[0] not in ("demo", "control"):
        sys.exit("Usage: lightdesk-session demo|control WIDTH FPS MBPS")
    mode, width, fps, mbps = args
    if (width not in {"1280", "1920", "2560", "3840"} or fps not in {"30", "60", "120"}
            or not mbps.isascii() or not mbps.isdecimal() or not 2 <= int(mbps) <= 24):
        sys.exit("Invalid quality")
    if mode == "control" and not (env.get("DISPLAY") or env.get("WAYLAND_DISPLAY")):
        sys.exit("No graphical session")
    os.execv("/usr/bin/python3", ["python3", "-I", str(root / "linux.py"), "--ssh-worker", *args, "h264"])

os.execv(root / "lightdesk", ["lightdesk", *args])
