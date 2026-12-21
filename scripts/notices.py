"""Collect per-target Rust notices from the local Cargo cache, without a fetch."""
import argparse
from functools import cache
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
TARGETS = (
    "aarch64-apple-darwin", "aarch64-apple-ios", "aarch64-linux-android",
    "x86_64-pc-windows-gnu", "x86_64-unknown-linux-gnu", "aarch64-unknown-linux-gnu",
)
NOTICE = re.compile(
    r"(?:unlicen[cs]e|licen[cs]es?|copying|copyright|notices?|third[._-]party|patents)(?:$|[-._])",
    re.IGNORECASE,
)


def cargo(command, *args):
    result = subprocess.run(
        ["cargo", command, "--offline", "--locked", "--color", "never", *args],
        cwd=ROOT, text=True, capture_output=True,
    )
    if result.returncode:
        missing = re.search(r"failed to download `([\w.+-]+ v[\w.+-]+)`", result.stderr)
        detail = f"missing {missing[1]}" if missing else "check the lockfile, target and local cache"
        raise SystemExit(f"Offline cargo {command} failed for {args[-1]} ({detail})")
    return result.stdout


@cache
def metadata(target):
    data = cargo("metadata", "--format-version", "1", "--filter-platform", target)
    packages = {}
    for package in json.loads(data)["packages"]:
        name = f"{package['name']} v{package['version']}"
        if name in packages:
            raise SystemExit(f"Ambiguous package source for {name}")
        packages[name] = package
    return packages


def dependencies(target):
    # Metadata alone can merge features from unrelated targets. Use the build graph
    # to select packages and the manifests to read their unmodified declarations.
    tree = cargo("tree", "--edges", "normal,build", "--prefix", "none", "--target", target)
    names = {" ".join(line.split()[:2]) for line in tree.splitlines()[1:]}
    packages = metadata(target)
    if names - packages.keys():
        # Cross-builds may have build scripts with dependencies specific to the host.
        rustc = subprocess.check_output(["rustc", "-vV"], text=True)
        host = re.search(r"^host: (\S+)", rustc, re.MULTILINE)[1]
        packages = {**metadata(host), **packages}
    missing = names - packages.keys()
    if missing:
        raise SystemExit(f"Missing metadata for {target}: {', '.join(sorted(missing))}")
    return [(name, packages[name]) for name in sorted(names)]


@cache
def notices(manifest, declared):
    root = Path(manifest).parent
    declared_file = root / declared if declared else None
    files = {}
    for path in sorted(root.rglob("*")):
        relative = path.relative_to(root)
        if not (NOTICE.match(path.name) or "LICENSES" in relative.parts or path == declared_file):
            continue
        if path.is_file() and not path.is_symlink():
            files[relative.as_posix()] = path.read_bytes()
    return files


def collect(target):
    summary = [f"LightDesk | Rust dependencies for {target} (normal + build)", ""]
    texts = {}
    missing = []
    packages = dependencies(target)
    for name, package in packages:
        files = notices(package["manifest_path"], package["license_file"])
        license_id = package["license"] or "No license expression"
        summary.append(f"{name} | {license_id} | {len(files)} files")
        if not files:
            missing.append(name)
        for filename, text in files.items():
            texts.setdefault(text, []).append(f"{name} / {filename}")

    summary.extend(["", "No separate notice text found (review manually)", *(missing or ["None"])])
    report = bytearray("\n".join(summary).encode())
    for text, sources in texts.items():
        report.extend(("\n\n=== " + "\n    ".join(sources) + " ===\n").encode())
        report.extend(text)
    return report, f"{len(packages)} packages, {len(missing)} without separate text"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("targets", nargs="*", default=TARGETS, metavar="TARGET")
    out = Path("dist/notices")
    for target in parser.parse_args().targets:
        if not re.fullmatch(r"[A-Za-z0-9_-]+", target):
            parser.error("expected a Rust target triple")
        report, stats = collect(target)
        (ROOT / out).mkdir(parents=True, exist_ok=True)
        filename = out / f"{target}.txt"
        (ROOT / filename).write_bytes(report)
        print(f"{filename} ({stats})")


if __name__ == "__main__":
    main()
