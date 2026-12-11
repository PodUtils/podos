#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Offline T-085 proposal tests. Run with Python 3 and jsonschema >= 4.18."""
import copy
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from jsonschema import Draft202012Validator

HERE = Path(__file__).resolve().parent
KERNELS = HERE.parents[2]
SCHEMA = json.loads((HERE / "schema.json").read_text())
EXAMPLES = json.loads((HERE / "examples.json").read_text())
VALIDATOR = Draft202012Validator(SCHEMA)
# See README: these payloads are samples, not binaries, boot receipts or release checks.
TARGETS = {
    "uml": ("um", "linux"), "uml-smp": ("um", "linux"), "uml-smp-bbr3": ("um", "linux"),
    "native-x86_64": ("x86", "bzImage"), "native-arm64": ("arm64", "Image"),
    "pvm-host": ("x86", "bzImage"), "pvm-guest": ("x86", "bzImage"),
    "tcg-arm64": ("arm64", "Image"), "tcg-riscv64": ("riscv", "Image"),
    "tcg-loongarch64": ("loongarch", "vmlinux"), "tcg-ppc64le": ("powerpc", "vmlinux"),
    "tcg-s390x": ("s390", "bzImage"), "lkl": ("lkl", "liblkl.a"),
}


def run(*args, env=None):
    return subprocess.run(args, check=True, capture_output=True, text=True, env=env).stdout


def candidate(doc):
    """The JSON shape plus cross-field checks JSON Schema alone cannot express."""
    if not VALIDATOR.is_valid(doc):
        return False
    req = doc["boot_requirements"]
    modes = {entry["mode"]: entry for entry in req["modes"]}
    if len(modes) != len(req["modes"]) or req["mode"] not in modes:
        return False
    default = modes[req["mode"]]
    if any(default[key] != req[key] for key in ("ncpus_verified", "isolation_grade")):
        return False
    # Distinct target policies. No other mode is implied by an architecture or role.
    policy = EXAMPLES[doc["target"]]
    if req["mode"] != policy["mode"]:
        return False
    allowed = {e["mode"] for e in policy["modes"]}
    for mode, entry in modes.items():
        counts, grade = entry["ncpus_verified"], entry["isolation_grade"]
        if mode not in allowed or counts != sorted(counts) or any(n > doc["vcpus_max"] for n in counts):
            return False
        if (mode == "host") != (grade == "none"):
            return False
        # No isolated/untrusted claim for a userspace process alone or for PVM.
        if mode in ("uml-ptrace", "uml-seccomp", "pvm-guest") and grade != "trusted":
            return False
    return True


def put(path, data):
    path.write_text(json.dumps(data, indent=1, sort_keys=True) + "\n")


def produce(base, target):
    arch, boot = TARGETS[target]
    d = base / ("lkl" if target == "lkl" else "kernel-" + target)
    d.mkdir(parents=True)
    names = [boot, "BUILDINFO.txt"]
    if arch == "um":
        names += ["bench.txt"]
    if target in ("native-x86_64", "native-arm64", "pvm-host"):
        names += ["linux-" + role + "-fixture-" + target + ".deb" for role in ("headers", "image")]
    if target == "pvm-guest":
        names += ["vmlinux"]
    if target == "lkl":
        names += ["headers.tar.gz"]
    for name in names:
        (d / name).write_bytes(("fixture " + name + "\n").encode())
    smp = "" if target == "uml" else "CONFIG_SMP=y\nCONFIG_NR_CPUS=8\n"
    (d / "config").write_text(smp + "CONFIG_EROFS_FS=y\nCONFIG_EROFS_FS_ZIP=y\nCONFIG_SECCOMP=y\n")
    env = dict(os.environ)
    env.pop("HOST_NOTES", None)
    if target == "pvm-host":
        env["HOST_NOTES"] = str(KERNELS / "linux/targets/pvm-host.host.json")
    run(sys.executable, "-I", KERNELS / "linux/artifact.py", d, target, "fixture", arch, boot,
        "static" if arch in ("um", "lkl") else "none", "fixture", env=env)
    path = d / "artifact.json"
    return path, json.loads(path.read_text())


class Contract(unittest.TestCase):
    def test_legacy_and_candidate(self):
        schema = os.getenv("POD_RELEASE_LEGACY_SCHEMA")
        legacy = Draft202012Validator(json.loads(Path(schema).read_text())) if schema else None
        Draft202012Validator.check_schema(SCHEMA)
        with tempfile.TemporaryDirectory() as tmp:
            for target in TARGETS:
                with self.subTest(target=target):
                    _, doc = produce(Path(tmp), target)
                    self.assertNotIn("boot_requirements", doc)
                    if legacy:
                        legacy.validate(doc)
                    if target not in EXAMPLES:
                        # LKL and every TCG architecture with no agreed ISA floor stay out.
                        doc["boot_requirements"] = EXAMPLES["tcg-arm64"]
                        self.assertFalse(candidate(doc))
                        continue
                    doc["boot_requirements"] = EXAMPLES[target]
                    self.assertTrue(candidate(doc))
                    if legacy:
                        self.assertTrue(any(e.validator == "additionalProperties" and
                                            "boot_requirements" in e.message for e in legacy.iter_errors(doc)))
                    roles = [f["role"] for f in doc["files"]]
                    self.assertEqual(roles.count("kernel"), 1)
                    self.assertEqual(roles.count("bench"), int(target.startswith("uml")))
                    if target == "pvm-host":
                        assets = [f["asset"] for f in doc["files"] if f["role"] == "package"]
                        self.assertEqual(sorted(n.split("-")[1] for n in assets), ["headers", "image"])
                        self.assertIn("cpu_features", doc["host_notes"])
                    if target == "pvm-guest":
                        self.assertEqual(set(roles), {"kernel", "kernel_elf", "kconfig", "buildinfo"})

    def test_reject_conflicting_claims(self):
        with tempfile.TemporaryDirectory() as tmp:
            _, doc = produce(Path(tmp), "uml-smp")
        req = copy.deepcopy(EXAMPLES["uml-smp"])
        doc["boot_requirements"] = req
        for field, val in (("mode", "kvm-guest"), ("isolation_grade", "untrusted"),
                           ("ncpus_verified", [2, 4]), ("static_release_compliant", "true"),
                           ("cpu_isa_level", "armv8-a"), ("new_key", True)):
            with self.subTest(field=field):
                self.assertFalse(candidate({**doc, "boot_requirements": {**req, field: val}}))
        rows = req["modes"]
        for row in ({"isolation_grade": "untrusted"}, {"mode": "kvm-guest"}, {"mode": rows[0]["mode"]},
                    {"ncpus_verified": [4, 2]}, {"ncpus_verified": [1, 1]}, {"ncpus_verified": [9]},
                    {"ncpus_verified": [True]}, {"ncpus_verified": [0]}, {"ncpus_verified": ["2"]}):
            with self.subTest(row=row):
                bad = {**req, "modes": [rows[0], {**rows[1], **row}]}
                self.assertFalse(candidate({**doc, "boot_requirements": bad}))
        for extra in ({"kind": "image"}, {"kind": "set"}, {"version": "emulator-fixture"},
                      {"files": []}, {"target": "unknown-target"}, {"arch": "x86"}):
            with self.subTest(extra=extra):
                self.assertFalse(candidate({**doc, **extra}))
        self.assertTrue(candidate({**doc, "boot_requirements": {**req, "static_release_compliant": False}}))

    def test_release_digest(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            src, out = work / "built", work / "assets"
            for target in TARGETS:
                path, doc = produce(src, target)
                if target in EXAMPLES:
                    doc["boot_requirements"] = EXAMPLES[target]
                    put(path, doc)
            run("bash", KERNELS / "release-assets.sh", src, out)

            def file(name, role):
                data = (out / name).read_bytes()
                return dict(role=role, asset=name, size=len(data), sha256=hashlib.sha256(data).hexdigest())

            # The real set writer needs one qualified tuple: a synthetic image and its rung line.
            disk, rung = "host-amd64.ext4.zst", "host-amd64-kvm.json"
            (out / disk).write_bytes(b"fixture disk")
            put(out / rung, {"fixture": True})
            image = dict(schema="podos-artifact-1", kind="image", target="host", release="fixture",
                         arch="amd64", trust="trusted_host", erofs_algorithms=["lz4"],
                         files=[file(disk, "ext4_zst"), file(rung, "rung")])
            put(out / "host-amd64-artifact.json", image)
            run(sys.executable, KERNELS / "sets.py", out, "fixture")
            desc = out / "set-amd64-artifact.json"
            digest = json.loads(desc.read_text())["set_digest"]
            self.assertNotIn("boot_requirements", json.loads(desc.read_text()))
            self.assertNotIn("boot_requirements", image)
            files = sorted(p for p in out.iterdir() if p.name not in ("SHA256SUMS", "RELEASE-NOTES.md"))
            (out / "SHA256SUMS").write_text("".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n"
                                                     for p in files))
            res = run(sys.executable, KERNELS / "sets.py", "--verify", out)
            self.assertIn("15 manifests checked against SHA256SUMS, 1 set descriptors, 0 faults", res)
            kernel = out / "native-x86_64-artifact.json"
            doc = json.loads(kernel.read_text())
            del doc["boot_requirements"]
            put(kernel, doc)
            # The manifest is covered by SHA256SUMS; an edit fails verification.
            with self.assertRaises(subprocess.CalledProcessError):
                run(sys.executable, KERNELS / "sets.py", "--verify", out)
            # The set digest still describes the same kernel and disk bytes.
            run(sys.executable, KERNELS / "sets.py", out, "fixture")
            self.assertEqual(json.loads(desc.read_text())["set_digest"], digest)


if __name__ == "__main__":
    unittest.main()
