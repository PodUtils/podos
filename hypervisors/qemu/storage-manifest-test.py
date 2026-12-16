#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Check binary members, source entries and rebuild suffixes on each host."""
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest

path = Path(__file__).resolve().parents[1] / "artifact.py"
spec = importlib.util.spec_from_file_location("artifact", path)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


class Manifest(unittest.TestCase):
    def test_storage(self):
        v, sources = mod.products()["qemu"]
        fuse = mod.pins(path.parent / "qemu" / "pin.env")["DEP_LIBFUSE_ASSET"]
        self.assertIn(fuse, sources)
        self.assertNotIn(fuse, mod.products()["qemu-pcid"][1])
        for rev in (v, v + ".2"):
            with self.subTest(version=rev), tempfile.TemporaryDirectory() as temp:
                d = Path(temp)
                for s in sources:
                    (d / s).write_bytes(s.encode())
                for arch in mod.ARCHS:
                    for name in ("qemu-storage-daemon", "qemu-nbd"):
                        with tarfile.open(d / f"{name}-{rev}-linux-{arch}.tar.gz", "w:gz") as arc:
                            member = tarfile.TarInfo("./bin/" + name)
                            data = f"{name}/{arch}".encode()
                            member.size = len(data)
                            arc.addfile(member, io.BytesIO(data))
                    (d / f"qemu-{rev}-linux-{arch}.linked.txt").write_text(f"libfuse3.a\tdep:libfuse\t-\t-\t{fuse}\n")
                cmd = [sys.executable, "-I", path, d, "podos-test"]
                subprocess.run(cmd, check=True, capture_output=True)
                for arch in mod.ARCHS:
                    files = json.loads((d / f"qemu-{arch}-artifact.json").read_text())["files"]
                    self.assertEqual({f["members"][0] for f in files if f["role"] == "binary"},
                                     {"./bin/qemu-nbd", "./bin/qemu-storage-daemon"})
                    for f in files:
                        self.assertEqual(f["sha256"], mod.sha256(d / f["asset"]))
                    self.assertEqual([f["asset"] for f in files if f["role"] == "linked"],
                                     [f"qemu-{rev}-linux-{arch}.linked.txt"])
                (d / fuse).unlink()
                p = subprocess.run(cmd, capture_output=True, text=True)
                self.assertNotEqual(p.returncode, 0)
                self.assertIn(fuse, p.stderr)


if __name__ == "__main__":
    unittest.main()
