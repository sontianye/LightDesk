"""Check negotiated codec, hardware decode and pixel feedback on macOS."""
import json
import os
import subprocess
import sys

binary = sys.argv[1] if len(sys.argv) > 1 else "target/debug/lightdesk"


def probe(width, fps, codec, scene, code=None):
    args = [binary, "--native-probe", str(width), str(fps), codec]
    if code:
        args.append("--direct")
    row = json.loads(subprocess.check_output(
        args, input=code, env=dict(os.environ, LIGHTDESK_DEMO=scene), timeout=35
    ))
    print(json.dumps(row), flush=True)
    assert row["width"] == width and row["height"] == width * 9 // 16
    assert row["codec"].lower().replace(".", "") == codec
    if scene == "scroll":
        assert row["reconstructedFPS"] > 0
    else:
        assert row["pointerSamples"] == 15


if os.getenv("DIRECT"):
    with subprocess.Popen([binary, "--managed", "--demo", "--direct"],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          env=dict(os.environ, LIGHTDESK_DEMO="pointer")) as host:
        try:
            invite = host.stdout.readline()
            assert invite.startswith(b"LD2-")
            probe(2560, 60, "h265", "pointer", invite)
        finally:
            host.stdin.close()
else:
    for w, f, c in [(1280, 60, "h265"), (2560, 60, "h264"), (2560, 60, "h265"),
                    (2560, 120, "h265"), (3840, 60, "h265"), (5120, 60, "h265")]:
        if w <= 2560:
            probe(w, f, c, "pointer")
        probe(w, f, c, "scroll")
