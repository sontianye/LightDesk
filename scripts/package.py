"""Package only known inputs. Work from the project root, without a Git checkout."""
import gzip
import io
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile

DIST = Path("dist")
APP = DIST / "LightDesk.app"
IOS = ["native/ios/*.swift", "native/ios/Icon*.png", "native/ios/Info.plist", "native/ios/PrivacyInfo.xcprivacy",
       "native/ios/Assets.xcassets/Contents.json", "native/ios/Assets.xcassets/AppIcon.appiconset/Contents.json",
       "native/ios/Assets.xcassets/AppIcon.appiconset/Icon1024.png",
       "native/ios/LightDesk.xcodeproj/project.pbxproj", "native/apple/*.swift", "native/apple/Bridge.h"]
SOURCE = IOS + [
    ".github/workflows/*.yml", ".github/ISSUE_TEMPLATE/*.yml", ".github/PULL_REQUEST_TEMPLATE.md",
    ".gitignore", ".swift-format", "Cargo.lock", "Cargo.toml", "Makefile", "build.rs",
    "README*.md", "CONTRIBUTING.md", "SECURITY.md", "CHANGELOG.md", "LICENSE", "NOTICE",
    "src/**/*.rs", "web/*.js", "web/*.html", "web/*.css",
    "native/*.py", "native/mac/*.swift", "native/mac/Info.plist", "native/windows/*.cpp",
    "native/windows/*.h", "native/android/*.c", "native/android/*.java", "native/android/AndroidManifest.xml",
    "tests/*.swift", "tests/*.py", "tests/*.cjs", "scripts/*.py", "scripts/*.sh", "scripts/Icon.swift",
    "scripts/*.nsi", "scripts/*.ps1",
    "docs/guide.md", "docs/validation*.md", "docs/benchmarks.md", "docs/release.md", "docs/signing.md", "docs/launch.md",
    "docs/dependencies.md", "docs/*-v[0-9]*.jsonl", "docs/playback.jsonl", "docs/run-*.csv", "docs/CodecProbe.swift",
    "docs/desktop.png", "docs/direct.png", "docs/phone.png", "docs/mobile-*.png", "docs/press/*.svg",
    "docs/press/ssh-desktop.gif",
]
PRIVATE = re.compile(
    rb"/(?:Users|home)/[\w.-]+/|-----BEGIN [A-Z ]*PRIVATE KEY-----"
    rb"|LD2-[a-zA-Z0-9_-]{43}|http://[^/\s]+/#[a-fA-F0-9]{32}"
)
LINK = re.compile(r"\]\(([^)#\s]+)(?:#[^)]*)?\)")


def select(patterns):
    files = sorted({p for pattern in patterns for p in Path(".").glob(pattern)})
    for p in files:
        if not p.is_file() or any(part.is_symlink() for part in (p, *p.parents)):
            raise SystemExit(f"Refusing non-regular input: {p}")
    return files


def source(out):
    files = select(SOURCE)
    if Path(".git").exists():
        tracked = set(subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0"))
        files = [p for p in files if str(p) in tracked]
        if Path("Cargo.toml") not in files:
            raise SystemExit("Package from a committed checkout with Cargo.toml")
    included = {p.resolve() for p in files}
    with gzip.GzipFile(fileobj=out, mode="wb", filename="", mtime=0) as gz, \
            tarfile.open(fileobj=gz, mode="w|") as archive:
        for p in files:
            data = p.read_bytes()
            if PRIVATE.search(data):
                raise SystemExit(f"Check private material in {p}")
            if p.suffix == ".md":
                for link in LINK.findall(data.decode()):
                    if ":" not in link and (p.parent / link).resolve() not in included:
                        raise SystemExit(f"Missing archive link: {p} -> {link}")
            # New headers omit local user/group names, file dates, extended attributes and ACLs.
            info = tarfile.TarInfo(f"LightDesk/{p}")
            info.size = len(data)
            info.mode = 0o755 if p.stat().st_mode & 0o111 else 0o644
            archive.addfile(info, io.BytesIO(data))


def ios(out):
    lib = "target/aarch64-apple-ios/release/liblightdesk_mobile.a"
    if not Path(lib).is_file():
        raise SystemExit(f"Missing {lib}")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for p in select(IOS + [lib]):
            archive.write(p, f"LightDesk-iOS/{p}")


def check_app():
    expected = {"Info.plist", "MacOS/LightDesk", "Resources/LightDesk.icns",
                "Resources/LightDesk.html", "_CodeSignature/CodeResources"}
    allowed = {APP / "Contents" / name for name in expected}
    directories = {p for path in allowed for p in path.parents}
    for path in [APP, *APP.rglob("*")]:
        if path.is_symlink() or path not in (directories if path.is_dir() else allowed):
            raise SystemExit(f"Unexpected app content, move this build aside: {path}")
        if path.is_file() and path.stat().st_nlink != 1:
            raise SystemExit(f"Refusing linked file: {path}")


if __name__ == "__main__":
    DIST.mkdir(exist_ok=True)
    if sys.argv[1] == "check-mac":
        if APP.exists() or APP.is_symlink():
            check_app()
    else:
        name, build = {"source": ("source.tar.gz", source), "ios": ("iOS-project.zip", ios)}[sys.argv[1]]
        with tempfile.TemporaryDirectory(dir=DIST) as staging:
            dest = Path(staging) / f"LightDesk-{name}"
            with dest.open("wb") as tmp:
                build(tmp)
            dest.replace(DIST / dest.name)
            print(DIST / dest.name)
