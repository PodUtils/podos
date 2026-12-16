#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Check the trust notice in the outputs that a launcher or reader gets."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class UmlTrust(unittest.TestCase):
    def test_release_flavors(self):
        for target, arch in (("uml", "um"), ("uml-smp", "um"), ("uml-smp-bbr3", "um"),
                             ("native-x86_64", "x86")):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                inp = root / "in" / f"kernel-{target}"
                inp.mkdir(parents=True)
                (inp / "linux").write_bytes(b"manifest fixture")
                (inp / "config").write_text("CONFIG_SECCOMP=y\n")
                subprocess.run(["python3", "-I", ROOT / "kernels/linux/artifact.py", inp,
                                target, "test", arch, "linux", "static"], check=True)
                out = root / "assets"
                subprocess.run([ROOT / "kernels/release-assets.sh", inp.parent, out],
                               stdout=subprocess.DEVNULL, check=True)
                manifest = json.loads((out / f"{target}-artifact.json").read_text())
                notes = (out / "RELEASE-NOTES.md").read_text()
                if arch != "um":
                    self.assertNotIn("uml", manifest)
                    self.assertNotIn("one trust domain", notes)
                    continue
                self.assertEqual(manifest["uml"]["default_mode"], "ptrace")
                self.assertIn("seccomp", manifest["uml"]["modes"])
                note = manifest["uml"]["seccomp_note"]
                phrases = ("one trust domain", "guest root", "Do not share", "outer sandbox")
                for phrase in phrases:
                    self.assertIn(phrase, note)
                    if target.startswith("uml-smp"):
                        self.assertIn(phrase, notes)
                if target == "uml":
                    self.assertNotIn("uml-smp and uml-smp-bbr3 require", notes)


if __name__ == "__main__":
    unittest.main()
