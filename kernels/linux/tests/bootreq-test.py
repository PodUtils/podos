#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Table tests of the kernel manifests (kernels/linux/artifact.py,
bootreq.py, the schema, the refusals of boot/hostneeds.c). Each table pins a
class of fault: a value that the build does not prove, or two fields that
contradict each other. With the module jsonschema, each verdict of
bootreq.shape() is compared with it. scripts/check.sh runs this file (check
manifests).
"""

import copy
import hashlib
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.dirname(HERE)]
import bootreq  # noqa: E402
from fixture import LINUX, STUB, TARGETS, elf, make, write  # noqa: E402

try:
    from jsonschema import Draft202012Validator
except ImportError:
    Draft202012Validator = None

with open(bootreq.SCHEMA, encoding="utf-8") as _f:
    SCHEMA = json.load(_f)


def manifest(target, **kw):
    with tempfile.TemporaryDirectory() as d:
        code, man, err = make(d, target, **kw)
        assert code == 0, err
        return man


def row(i, **kw):
    return lambda m: m["boot_requirements"]["modes"][i].update(kw)


def req(**kw):
    return lambda m: m["boot_requirements"].update(kw)


class KernelManifest(unittest.TestCase):
    def refuse(self, good, table):
        for name, edit in table.items():
            with self.subTest(name):
                man = copy.deepcopy(good)
                edit(man)
                bad = bootreq.shape(man, SCHEMA, SCHEMA)
                if Draft202012Validator:
                    self.assertEqual(not bad, Draft202012Validator(SCHEMA).is_valid(man), bad)
                self.assertTrue(bootreq.faults(man))

    def test_each_target(self):
        want = {
            "uml": ("x86-64-v1", ["uml-ptrace"], [1]),
            "uml-smp": ("x86-64-v1", ["uml-ptrace", "uml-seccomp"], [1]),
            "uml-inproc": ("x86-64-v1", ["uml-inproc"], [2]),
            "native-x86_64": ("x86-64-v1", ["host", "kvm-guest", "tcg-guest"], []),
            "native-arm64": ("armv8-a", ["host", "kvm-guest", "tcg-guest"], []),
            "pvm-guest": ("x86-64-v1", ["pvm-guest", "kvm-guest", "tcg-guest"], []),
            "pvm-host": ("x86-64-v1", ["host", "kvm-guest", "tcg-guest"], []),
            "tcg-riscv64": ("rv64gc", ["tcg-guest"], [2]),
            "tcg-s390x": ("z196", ["tcg-guest"], [2]),
            "tcg-ppc64le": ("power8", ["tcg-guest"], [2]),
            "tcg-loongarch64": ("loongarch64", ["tcg-guest"], [2]),
            "tcg-arm64": ("armv8-a", ["tcg-guest"], [2]),
            "lkl": None,
        }
        self.assertEqual(set(want), set(TARGETS))
        for target, facts in want.items():
            with self.subTest(target=target):
                man = manifest(target)
                self.assertEqual((man["schema"], man["kind"]), ("podos-artifact-2", "kernel" if facts else "library"))
                self.assertEqual(bootreq.faults(man), [])
                if Draft202012Validator:
                    Draft202012Validator(SCHEMA).validate(man)
                if facts is None:
                    self.assertNotIn("boot_requirements", man)
                    continue
                r = man["boot_requirements"]
                self.assertEqual((r["cpu_isa_level"], [m["mode"] for m in r["modes"]], r["modes"][0]["ncpus_verified"]), facts)

    def test_values_of_the_record(self):
        rows = {r["mode"]: r for r in manifest("uml-smp")["boot_requirements"]["modes"]}
        self.assertEqual(rows["uml-seccomp"]["ncpus_verified"], [2, 4])
        self.assertEqual((rows["uml-ptrace"]["ncpus_max"], rows["uml-seccomp"]["ncpus_max"]), (1, 8))
        self.assertEqual((rows["uml-ptrace"]["needs"], rows["uml-seccomp"]["needs"]), (["ptrace"], ["seccomp-filter"]))
        self.assertEqual((rows["uml-ptrace"]["cmdline"], rows["uml-seccomp"]["cmdline"]), (["seccomp=off"], ["seccomp=on"]))
        # No sandbox on the host of the check: not known, which is not false.
        self.assertIsNone(rows["uml-ptrace"]["gvisor"])
        one = manifest("uml-inproc")["boot_requirements"]["modes"][0]
        self.assertEqual((one["cpu_flags"], one["gvisor"], one["host_tasks"]), (["fsgsbase", "xsave"], False, "process-cpu"))
        self.assertEqual(manifest("pvm-guest")["boot_requirements"]["modes"][0]["virtio"], ["pci", "mmio"])
        host = manifest("pvm-host")
        self.assertEqual(host["boot_requirements"]["modes"][0]["cpu_flags"], ["fsgsbase", "rdtscp", "cx16"])
        self.assertNotIn("cpu_features", host["host_notes"])

    def test_the_log_lines_are_those_of_the_boot_checks(self):
        text = ""
        for name in ("check.sh", "check-inproc.sh"):
            with open(os.path.join(LINUX, "boot", name), encoding="utf-8") as f:
                text += f.read()
        for mode, line in bootreq.LOG_LINES.items():
            self.assertIn(line.replace("{ncpus}", "1" if mode == "uml-ptrace" else "2"), text)

    def test_the_build_stops(self):
        ptrace = "boot uml-ptrace 1\nboot uml-seccomp 1\n"
        table = {
            "a CPU level of the build host": ("native-x86_64", {"march": " -march=native"}, "no CPU level"),
            "two CPU levels": ("native-x86_64", {"march": " -march=x86-64 -march=x86-64-v3"}, "more than one"),
            "no compiler words of x86": ("native-x86_64", {"march": ""}, "no CPU level"),
            "a required CPU feature": ("native-x86_64", {"conf": "CONFIG_X86_REQUIRED_FEATURE_MOVBE=y\n"}, "MOVBE"),
            "riscv without an FPU": ("tcg-riscv64", {"conf": "CONFIG_FPU=n\n"}, "no CPU level"),
            "riscv with vectors": ("tcg-riscv64", {"march": " -march=rv64imacv"}, "no CPU level"),
            "an old record": ("uml", {"stale": True}, "not of this kernel"),
            "an empty record": ("tcg-arm64", {"record": ""}, "no boot"),
            "an unknown line": ("tcg-arm64", {"record": "boot tcg-guest two\n"}, "unknown line"),
            "a mode of another kernel": ("tcg-arm64", {"record": "boot kvm-guest 2\n"}, "does not have"),
            "a UML mode that no boot proved": ("uml-smp", {"record": "boot uml-ptrace 1\n" + STUB}, "uml-seccomp"),
            "seccomp mode of uml": ("uml", {"record": "boot uml-ptrace 1\nboot uml-seccomp 1\n" + STUB}, "does not have: uml-seccomp"),
            "a UML mode with no refusal": ("uml-smp", {"record": ptrace}, "no refusal"),
            "a refusal that nothing needs": ("uml-smp", {"record": ptrace + STUB.replace("fail", "ok")}, "has a boot, needs"),
            "more CPUs than the kernel has": ("tcg-arm64", {"record": "boot tcg-guest 9\n"}, "above ncpus_max"),
            "two CPUs with ptrace": ("uml-smp", {"record": "boot uml-ptrace 2\nboot uml-seccomp 2\n" + STUB}, "above ncpus_max"),
            "a dynamic program": ("uml", {"image": elf([(3, b"/lib/ld.so\0")])}, "PT_INTERP"),
            "a library": ("uml", {"image": elf([(2, struct.pack("<QQQQ", 1, 5, 0, 0))])}, "DT_NEEDED"),
            "no ELF program": ("uml", {"image": b"#!/bin/sh\n"}, "ELF64"),
            "wrfsbase in a stub kernel": ("uml", {"image": elf(body=b"\xf3\x48\x0f\xae\xd1")}, "wrfsbase"),
            "no wrfsbase in inproc": ("uml-inproc", {"image": elf()}, "wrfsbase"),
        }
        for name, (target, change, why) in table.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as d:
                code, man, err = make(d, target, **change)
                self.assertEqual((code, man), (1, None), err)
                self.assertIn(why, err)
        # A dist with no boot check at all.
        with tempfile.TemporaryDirectory() as d:
            write(os.path.join(d, "linux"), elf())
            write(os.path.join(d, "config"), "")
            env = dict(os.environ, BOOT_RECORD=os.path.join(d, "none"))
            p = subprocess.run([sys.executable, "-I", os.path.join(LINUX, "artifact.py"), d, "uml", "t", "um", "linux", "static"],
                               env=env, capture_output=True, text=True, check=False)
            self.assertEqual(p.returncode, 1)
            self.assertIn("run the boot step first", p.stderr)

    def test_static_pie_is_static(self):
        self.assertEqual(manifest("uml", image=elf([(2, struct.pack("<QQQQ", 5, 1, 0, 0))]))["linking"], "static")

    def test_contradictions(self):
        self.refuse(manifest("uml-smp"), {
            "the old schema": lambda m: m.update(schema="podos-artifact-1"),
            "no kind": lambda m: m.pop("kind"),
            "a library that boots": lambda m: m.update(kind="library"),
            "a kernel without the field": lambda m: m.pop("boot_requirements"),
            "an old field": lambda m: m.update(vcpus_max=8),
            "an unknown role": lambda m: m["files"][0].update(role="l2_kernel"),
            "a short sum": lambda m: m["files"][0].update(sha256="0" * 63),
            "a file twice": lambda m: m["files"].append(copy.deepcopy(m["files"][0])),
            "no kernel file": lambda m: m.update(files=[f for f in m["files"] if f["role"] != "kernel"]),
            "a UML kernel that is an image": lambda m: m.update(linking="none"),
            "a level of another arch": req(cpu_isa_level="armv8-a"),
            "an unknown level": req(cpu_isa_level="unknown"),
            "an unknown field": req(extra=1),
            "a copy of the default mode": req(mode="uml-ptrace"),
            "a missing field": lambda m: m["boot_requirements"].pop("static_release_compliant"),
            "static is a word": req(static_release_compliant="true"),
            "static is false": req(static_release_compliant=False),
            "no mode": req(modes=[]),
            "a mode twice": lambda m: m["boot_requirements"]["modes"].append(copy.deepcopy(m["boot_requirements"]["modes"][0])),
            "a mode of a VM": row(1, mode="kvm-guest"),
            "a boundary that is none": row(1, isolation_grade="untrusted"),
            "no trust note": row(1, trust_note=None),
            "the log line of another mode": row(1, log_line=bootreq.LOG_LINES["uml-ptrace"]),
            "counts that fall": row(1, ncpus_verified=[4, 2]),
            "a count twice": row(1, ncpus_verified=[2, 2]),
            "a count of zero": row(1, ncpus_verified=[0]),
            "a count that is true": row(1, ncpus_verified=[True]),
            "a count above the most": row(1, ncpus_verified=[9]),
            "ptrace with SMP": row(0, ncpus_max=8),
            "words of another mode": row(1, cmdline=["seccomp=off"]),
            "an unknown need": row(1, needs=["seccomp"]),
            "the need of a VM": row(1, needs=["kvm"]),
            "no need": row(1, needs=[]),
            "gvisor is a word": row(1, gvisor="no"),
            "no host_tasks": row(1, host_tasks=None),
            "virtio of a UML mode": row(1, virtio=["pci"]),
            "an unknown field of a mode": row(1, extra=1),
        })
        self.refuse(manifest("native-x86_64"), {
            "kvm that needs nothing": row(1, needs=[]),
            "a guest with no virtio": row(2, virtio=[]),
            "a host with virtio": row(0, virtio=["pci"]),
            "gvisor of a VM": row(2, gvisor=True),
            "two numbers of CPUs": row(2, ncpus_max=4),
        })
        self.refuse(manifest("lkl"), {"a library named kernel": lambda m: m.update(kind="kernel"),
                                      "no library file": lambda m: m.update(files=m["files"][:1])})

    def test_the_needs_of_the_schema_are_those_of_the_check(self):
        with open(os.path.join(LINUX, "boot", "hostneeds.c"), encoding="utf-8") as f:
            tested = set(re.findall(r'^\t\{ "([a-z-]+)", SYS_', f.read().split('{ "", ')[0], re.M))
        words = set(SCHEMA["$defs"]["mode"]["properties"]["needs"]["items"]["enum"])
        self.assertEqual(tested, words - {"kvm", "kvm-pvm"})
        self.assertTrue(tested)

    def test_a_release(self):
        """--verify over the assets that release-assets.sh makes."""
        with tempfile.TemporaryDirectory() as d:
            os.makedirs(os.path.join(d, "in"))
            for t in ("uml-smp", "uml-inproc", "pvm-guest", "lkl"):
                self.assertEqual(make(d, t)[0], 0)
                os.rename(os.path.join(d, t), os.path.join(d, "in", "lkl" if t == "lkl" else "kernel-" + t))
            out = os.path.join(d, "out")
            assets = [os.path.join(os.path.dirname(LINUX), "release-assets.sh"), os.path.join(d, "in"), out]
            subprocess.run(assets, check=True, stdout=subprocess.DEVNULL)
            names = [f"{t}-artifact.json" for t in ("lkl", "pvm-guest", "uml-inproc", "uml-smp")]
            self.assertEqual(bootreq.verify(out), (names, []))
            path = os.path.join(out, "uml-smp-artifact.json")
            with open(path, encoding="utf-8") as f:
                good = json.load(f)
            edits = {
                "one manifest without the field": lambda m: m.pop("boot_requirements"),
                "the modes are not those of the .config": lambda m: m["boot_requirements"]["modes"].pop(),
                "the CPUs are not those of the .config": row(1, ncpus_max=2),
                "the flags are not those of the program": row(0, cpu_flags=["avx2"]),
                "the old schema": lambda m: m.update(schema="podos-artifact-1"),
            }
            for name, edit in edits.items():
                with self.subTest(name):
                    man = copy.deepcopy(good)
                    edit(man)
                    write(path, json.dumps(man))
                    self.assertEqual(len(bootreq.verify(out)[1]), 1)
            # A wrong manifest stops the assets of a release.
            write(os.path.join(d, "in", "kernel-uml-smp", "artifact.json"), json.dumps(man))
            self.assertNotEqual(subprocess.run(assets, check=False, capture_output=True).returncode, 0)


class LaterBoot(unittest.TestCase):
    """bootreq.py --boot: the boot of pvm-guest under pvm-host (T-159)."""

    def test_boot(self):
        good = "smp: Brought up 1 node, 4 CPUs\npodos-pvm: guest-image {sha}\n[ 0.1] smp: Brought up 1 node, 2 CPUs\r\nPODOS-BOOT-OK\n"
        table = {
            "good": ("pvm-guest", good, 0),
            "another kernel": ("pvm-guest", good.replace("{sha}", "0" * 64), 1),
            "no kernel named": ("pvm-guest", good.replace("guest-image", "image"), 1),
            "the boot failed": ("pvm-guest", good.replace("BOOT-OK", "BOOT-FAIL"), 1),
            "only the host has CPUs": ("pvm-guest", good.replace("[ 0.1] smp: Brought up 1 node, 2 CPUs", ""), 1),
            "no such mode": ("host", good, 1),
        }
        for name, (mode, log, want) in table.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as d:
                self.assertEqual(make(d, "pvm-guest")[0], 0)
                out = os.path.join(d, "pvm-guest")
                with open(os.path.join(out, "artifact.json"), "rb") as f:
                    before = f.read()
                write(os.path.join(out, "SHA256SUMS"), "0" * 64 + "  artifact.json\n" + "1" * 64 + "  bzImage\n")
                sha = {f["role"]: f["sha256"] for f in json.loads(before)["files"]}["kernel"]
                write(os.path.join(d, "console"), log.replace("{sha}", sha))
                p = subprocess.run([sys.executable, "-I", os.path.join(LINUX, "bootreq.py"), "--boot", out, mode, os.path.join(d, "console")],
                                   capture_output=True, text=True, check=False)
                self.assertEqual(p.returncode, want, p.stderr)
                with open(os.path.join(out, "artifact.json"), "rb") as f:
                    after = f.read()
                if want:
                    self.assertEqual(before, after)
                    continue
                rows = {r["mode"]: r["ncpus_verified"] for r in json.loads(after)["boot_requirements"]["modes"]}
                self.assertEqual(rows["pvm-guest"], [2])
                self.assertEqual(rows["tcg-guest"], [2])
                with open(os.path.join(out, "SHA256SUMS"), encoding="ascii") as f:
                    self.assertEqual(f.read(), hashlib.sha256(after).hexdigest() + "  artifact.json\n" + "1" * 64 + "  bzImage\n")


if __name__ == "__main__":
    unittest.main()
