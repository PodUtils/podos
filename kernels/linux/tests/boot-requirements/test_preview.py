#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Offline receipt integration tests. Only the guest launch is simulated here."""

import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import runpy
import sys
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
spec = importlib.util.spec_from_file_location("boot_preview", ROOT / "kernels/linux/boot-preview/preview.py")
preview = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preview)


class Checks(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        base = Path(self.temp.name)
        self.d = base / "built" / "uml-smp"
        self.d.mkdir(parents=True)
        self.state = base / "receipts"
        self.state.mkdir(mode=0o700)
        subprocess.run(
            ["cc", "-x", "c", "-static", "-s", "-o", self.d / "linux", "-"],
            input=b"int main(void){return 0;}",
            check=True,
        )
        (self.d / "BUILDINFO.txt").write_text("synthetic release payload\n")
        (self.d / "config").write_text("CONFIG_SMP=y\nCONFIG_NR_CPUS=8\nCONFIG_SECCOMP=y\n")
        subprocess.run(
            [
                sys.executable,
                "-I",
                ROOT / "kernels/linux/artifact.py",
                self.d,
                "uml-smp",
                "fixture",
                "um",
                "linux",
                "static",
            ],
            check=True,
        )
        self.original = {f.name: f.read_bytes() for f in self.d.iterdir()}
        self.a = SimpleNamespace(
            command="probe",
            dist=self.d,
            state=self.state,
            run="a" * 32,
            mode="seccomp",
            cpus=2,
            pin=preview.sha(self.original["artifact.json"]),
            cc="cc",
        )
        self.runpath = self.state / self.a.run

    def sim(self, args, work):
        # The probe must launch its private copy of the *final* kernel, not a build-tree path.
        self.assertNotEqual(Path(args[0]).resolve(), (self.d / "linux").resolve())
        self.assertEqual(Path(args[0]).read_bytes(), self.original["linux"])
        ctx = json.loads((self.runpath / "request.json").read_text())
        return (
            "UML userspace mode: seccomp, ncpus 2\nPODOS-PREVIEW-OK "
            + ctx["challenge"]
            + " online=0-1\nreboot: Power down\n"
        ).encode()

    def passed(self):
        with patch.object(preview, "boot", self.sim):
            preview.execute(self.a)
        self.a.command = "verify"

    def test_dist_unchanged(self):
        self.passed()
        stream = io.StringIO()
        with contextlib.redirect_stdout(stream):
            preview.execute(self.a)
        doc = json.loads(stream.getvalue())
        runpy.run_path(str(ROOT / "kernels/linux/boot-preview/contract.py"))["validate"](doc)
        req = doc.pop("boot_requirements")
        self.assertEqual(doc, json.loads(self.original["artifact.json"]))
        self.assertEqual(req["ncpus_verified"], [])
        self.assertEqual(req["modes"][1]["ncpus_verified"], [2])
        self.assertEqual(req["cpu_isa_level"], "unknown")
        self.assertTrue(req["static_release_compliant"])
        # Normal dist bytes and schema do not change, including the original pinned manifest.
        self.assertEqual(self.original, {f.name: f.read_bytes() for f in self.d.iterdir()})
        self.a.command = "probe"
        with self.assertRaises(FileExistsError):
            preview.execute(self.a)

    def test_replay_and_tamper(self):
        self.passed()
        for attr, wrong in (("pin", "0" * 64), ("mode", "ptrace"), ("cpus", 3), ("run", "b" * 32)):
            with (
                self.subTest(attr=attr),
                patch.object(self.a, attr, wrong),
                self.assertRaises((ValueError, OSError)),
            ):
                preview.execute(self.a)
        log = self.runpath / "console.log"
        orig = log.read_bytes()
        log.write_bytes(orig + b"\n")
        with self.assertRaisesRegex(ValueError, "receipt mismatch"):
            preview.execute(self.a)
        log.write_bytes(orig)
        result = self.runpath / "passed.json"
        data = json.loads(result.read_text())
        data["context"]["run"] = "c" * 32
        result.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, "receipt mismatch"):
            preview.execute(self.a)
        (self.d / "linux").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "bad kernel digest"):
            preview.execute(self.a)

    def test_foreign_completed_run(self):
        self.passed()
        first = self.runpath
        self.a.command = "probe"
        self.a.run = "b" * 32
        self.runpath = self.state / self.a.run
        self.passed()
        # Two valid attempts of the very same target, mode, count and pin.
        for name in ("passed.json", "console.log"):
            (self.runpath / name).write_bytes((first / name).read_bytes())
        with self.assertRaisesRegex(ValueError, "stale"):
            preview.execute(self.a)
        # Swapping the whole directory's contents still cannot change the
        # caller's independent run ID into that of the replayed request.
        (self.runpath / "request.json").write_bytes((first / "request.json").read_bytes())
        with self.assertRaisesRegex(ValueError, "run context mismatch"):
            preview.execute(self.a)

    def test_mode_count_and_proof(self):
        ctx = {"mode": "seccomp", "cpus": 2, "max": 8, "challenge": "c" * 32}
        good = f"UML userspace mode: seccomp, ncpus 2\nPODOS-PREVIEW-OK {ctx['challenge']} online=0-1\nreboot: Power down\n"
        self.assertEqual(preview.observed(good.encode(), ctx), 2)
        for old, new in (
            ("seccomp", "ptrace"),
            ("ncpus 2", "ncpus 1"),
            ("online=0-1", "online=0"),
            ("0-1", "0,0"),
            ("0-1", "1-0"),
            ("0-1", "0,8"),
            ("c" * 32, "a" * 32),
            ("Power down", "panic"),
            ("reboot:", "PODOS-PREVIEW-FAIL\nreboot:"),
        ):
            with self.subTest(new=new), self.assertRaises(ValueError):
                preview.observed(good.replace(old, new).encode(), ctx)
        with patch.object(preview, "boot", return_value=b"panic\n"), self.assertRaises(ValueError):
            preview.execute(self.a)
        self.assertFalse((self.runpath / "passed.json").exists())

    def test_reject_bad_layout(self):
        for where in (self.d, self.d.parent, self.d.parent / "sibling"):
            where.mkdir(mode=0o700, exist_ok=True)
            with (
                self.subTest(where=where),
                patch.object(self.a, "state", where),
                self.assertRaisesRegex(ValueError, "disjoint"),
            ):
                preview.execute(self.a)
        self.state.chmod(0o755)
        with self.assertRaisesRegex(ValueError, "owner-only"):
            preview.execute(self.a)
        self.state.chmod(0o700)
        (self.d / "receipt.json").write_text("{}")
        with self.assertRaisesRegex(ValueError, "unmanifested"):
            preview.execute(self.a)
        (self.d / "receipt.json").unlink()
        os.rename(self.d / "linux", self.state / "elsewhere")
        (self.d / "linux").symlink_to(self.state / "elsewhere")
        with self.assertRaises(OSError):
            preview.execute(self.a)


if __name__ == "__main__":
    unittest.main()
