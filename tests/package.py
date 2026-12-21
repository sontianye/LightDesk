"""Exercise release packaging against disposable input, never an installed app."""
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "package.py"


class ArchiveTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / "native/mac").mkdir(parents=True)
        self.file = self.root / "native/mac/Example.swift"
        self.file.write_text("// Hello!")

    def package(self, command="source", failure=False):
        result = subprocess.run([sys.executable, SCRIPT, command], cwd=self.root, capture_output=True)
        self.assertEqual(result.returncode != 0, failure, result.stderr)
        return self.root / "dist/LightDesk-source.tar.gz"

    def test_repeatable_and_private(self):
        (self.file.parent / "SSHHosts.plist").write_text("personal")
        (self.root / ".env").write_text("personal")
        data = self.package().read_bytes()
        self.file.touch()
        output = self.package()
        self.assertEqual(data, output.read_bytes())
        with tarfile.open(output) as archive:
            member, = archive.getmembers()
            self.assertEqual(member.name, "LightDesk/native/mac/Example.swift")
            self.assertEqual((member.uid, member.gid, member.uname, member.gname, member.mtime), (0, 0, "", "", 0))

    def test_reject_private_material_and_broken_links(self):
        for bad in ["LD2-" + "x" * 43, "/" + "Users/example/source",
                    "http://localhost:7040/#" + "a" * 32, "-----BEGIN " + "PRIVATE KEY-----"]:
            self.file.write_text(bad)
            self.package(failure=True)
        self.file.write_text("")
        (self.root / "README.md").write_text("[missing](dist/app.zip)")
        self.package(failure=True)

    def test_reject_symlink_and_custom_bundle(self):
        self.file.with_name("Link.swift").symlink_to(self.file)
        self.package(failure=True)
        resources = self.root / "dist/LightDesk.app/Contents/Resources"
        resources.mkdir(parents=True)
        self.package("check-mac")
        (resources / "SSHHosts.plist").write_text("personal")
        self.package("check-mac", failure=True)


if __name__ == "__main__":
    unittest.main()
