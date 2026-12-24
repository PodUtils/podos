#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Check the trust notice in the outputs that a launcher or reader gets."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "kernels/linux/tests"))
from fixture import make  # noqa: E402

PHRASES = ("one trust domain", "guest root", "Do not share", "outer sandbox")


class UmlTrust(unittest.TestCase):
    def test_release_flavors(self):
        for target in ("uml", "uml-smp", "native-x86_64"):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                code, _, err = make(tmp, target)
                self.assertEqual(code, 0, err)
                (root / "in").mkdir()
                (root / target).rename(root / "in" / f"kernel-{target}")
                out = root / "assets"
                subprocess.run([ROOT / "kernels/release-assets.sh", root / "in", out],
                               stdout=subprocess.DEVNULL, check=True)
                modes = json.loads((out / f"{target}-artifact.json").read_text())["boot_requirements"]["modes"]
                notes = (out / "RELEASE-NOTES.md").read_text()
                if target == "native-x86_64":
                    self.assertEqual({m["trust_note"] for m in modes}, {None})
                    self.assertNotIn("one trust domain", notes)
                    continue
                self.assertEqual([m["mode"] for m in modes], ["uml-ptrace", "uml-seccomp"])
                self.assertIn("outer sandbox", modes[0]["trust_note"])
                for phrase in PHRASES:
                    self.assertIn(phrase, modes[1]["trust_note"])
                    if target.startswith("uml-smp"):
                        self.assertIn(phrase, notes)
                if target == "uml":
                    self.assertNotIn("uml-smp and uml-smp-bbr3 require", notes)


if __name__ == "__main__":
    unittest.main()
