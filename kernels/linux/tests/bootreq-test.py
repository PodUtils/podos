#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Table tests of boot_requirements (kernels/linux/bootreq.py, artifact.py,
the schema, the refusals of boot/hostneeds.c). Each table pins a class of
fault: a value that the build does not prove, or two fields that contradict
each other. With the module jsonschema, each verdict of bootreq.shape() is
compared with it. scripts/check.sh runs this file (check manifests).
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
LINUX = os.path.dirname(HERE)
sys.path.insert(0, LINUX)
import bootreq  # noqa: E402

try:
    from jsonschema import Draft202012Validator
except ImportError:
    Draft202012Validator = None

with open(bootreq.SCHEMA, encoding="utf-8") as _f:
    SCHEMA = json.load(_f)
V1 = "".join(f"CONFIG_X86_REQUIRED_FEATURE_{x}=y\n" for x in ("ALWAYS", "CX8", "CMOV", "FXSR", "XMM2", "LM"))
SMP = "CONFIG_SMP=y\nCONFIG_NR_CPUS=8\n"
VIRTIO = SMP + "CONFIG_VIRTIO_PCI=y\n"
STUB = "refused uml-ptrace ptrace fail\nrefused uml-ptrace memfd ok\nrefused uml-seccomp seccomp-filter fail\n"
# target: arch, boot image, .config, compiler words, record, other files.
TARGETS = {
    "uml": ("um", "linux", "", "", "boot uml-ptrace 1\nboot uml-seccomp 1\n" + STUB + "gvisor uml-ptrace fail\n", ()),
    "uml-smp": ("um", "linux", SMP, "", "boot uml-seccomp 4\nboot uml-seccomp 2\nboot uml-seccomp 2\nboot uml-ptrace 1\n" + STUB, ()),
    "uml-inproc": ("um", "linux", SMP + "CONFIG_UML_INPROC=y\n", "",
                   "boot uml-inproc 2\nrefused uml-inproc syscall-user-dispatch fail\ngvisor uml-inproc fail\n", ()),
    "native-x86_64": ("x86", "bzImage", V1 + VIRTIO + "CONFIG_KVM_GUEST=y\n", " -march=x86-64", "boot tcg-guest 2\nboot kvm-guest 2\n",
                      ("linux-image-x.deb",)),
    "native-arm64": ("arm64", "Image", VIRTIO + "CONFIG_PARAVIRT=y\n", "", "boot tcg-guest 2\n", ("linux-image-y.deb",)),
    "pvm-guest": ("x86", "bzImage", V1 + VIRTIO + "CONFIG_VIRTIO_MMIO=y\nCONFIG_KVM_GUEST=y\nCONFIG_PVM_GUEST=y\n", " -march=x86-64",
                  "boot tcg-guest 2\n", ("vmlinux",)),
    "tcg-riscv64": ("riscv", "Image", VIRTIO + "CONFIG_FPU=y\n", " -march=rv64imac_zicsr_zifencei", "boot tcg-guest 2\n", ()),
    "tcg-s390x": ("s390", "bzImage", VIRTIO + "CONFIG_S390_GUEST=y\n", " -march=z196", "boot tcg-guest 2\n", ()),
    "tcg-ppc64le": ("powerpc", "vmlinux", VIRTIO, " -mcpu=power8", "boot tcg-guest 2\n", ()),
    "tcg-loongarch64": ("loongarch", "vmlinux", VIRTIO, " -march=loongarch64", "boot tcg-guest 2\n", ()),
    "tcg-arm64": ("arm64", "Image", VIRTIO, "", "boot tcg-guest 2\n", ()),
}


def elf(phdrs=(), body=b""):
    """A small ELF64 program with the program headers (type, bytes)."""
    head = b"\x7fELF\x02\x01\x01" + bytes(9) + struct.pack("<HHIQQQIHHHHHH", 2, 62, 1, 0, 64, 0, 0, 64, 56, len(phdrs), 0, 0, 0)
    at, table, data = 64 + 56 * len(phdrs), b"", b""
    for kind, part in phdrs:
        table += struct.pack("<IIQQQQQQ", kind, 4, at + len(data), 0, 0, len(part), len(part), 8)
        data += part
    return head + table + data + body


def sha(data):
    return hashlib.sha256(data).hexdigest()


def write(path, data):
    with open(path, "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode())


def make(d, target, image=None, record=None, conf="", march=None, stale=False):
    """Run artifact.py as build.sh dist does: (exit code, manifest, errors)."""
    arch, boot, base, words, rec, more = TARGETS[target]
    out = os.path.join(d, target)
    os.makedirs(out)
    if image is None:
        image = elf(body=b"\xf3\x48\x0f\xae\xd0" if target == "uml-inproc" else b"") if arch == "um" else b"image"
    for name in more:
        write(os.path.join(out, name), name)
    write(os.path.join(out, boot), image)
    write(os.path.join(out, "config"), base + conf)
    write(os.path.join(d, "built"), b"with debug" + image)
    write(os.path.join(d, "record"), f"image {sha(b'other' if stale else b'with debug' + image)}\n" + (rec if record is None else record))
    env = dict(os.environ, BOOT_RECORD=os.path.join(d, "record"), BOOT_BUILT=os.path.join(d, "built"),
               KERNEL_MARCH=words if march is None else march)
    p = subprocess.run([sys.executable, "-I", os.path.join(LINUX, "artifact.py"), out, target, "test", arch, boot,
                        "static" if arch == "um" else "none"], env=env, capture_output=True, text=True, check=False)
    path = os.path.join(out, "artifact.json")
    man = None
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            man = json.load(f)
    return p.returncode, man, p.stderr


def manifest(target, **kw):
    with tempfile.TemporaryDirectory() as d:
        code, man, err = make(d, target, **kw)
        assert code == 0, err
        return man


class BootRequirements(unittest.TestCase):
    def shape(self, req):
        """The verdict of bootreq.shape(), which must be that of jsonschema."""
        bad = bootreq.shape(req, SCHEMA, SCHEMA)
        if Draft202012Validator:
            self.assertEqual(not bad, Draft202012Validator(SCHEMA).is_valid(req), bad)
        return bad

    def test_each_target(self):
        want = {
            "uml": ("x86-64-v1", ["uml-ptrace", "uml-seccomp"], [1]),
            "uml-smp": ("x86-64-v1", ["uml-ptrace", "uml-seccomp"], [1]),
            "uml-inproc": ("x86-64-v1", ["uml-inproc"], [2]),
            "native-x86_64": ("x86-64-v1", ["host", "kvm-guest", "tcg-guest"], []),
            "native-arm64": ("armv8-a", ["host", "kvm-guest", "tcg-guest"], []),
            "pvm-guest": ("x86-64-v1", ["pvm-guest", "kvm-guest", "tcg-guest"], []),
            "tcg-riscv64": ("rv64gc", ["tcg-guest"], [2]),
            "tcg-s390x": ("z196", ["tcg-guest"], [2]),
            "tcg-ppc64le": ("power8", ["tcg-guest"], [2]),
            "tcg-loongarch64": ("loongarch64", ["tcg-guest"], [2]),
            "tcg-arm64": ("armv8-a", ["tcg-guest"], [2]),
        }
        self.assertEqual(set(want), set(TARGETS))
        for target, (level, modes, counts) in want.items():
            with self.subTest(target=target):
                man = manifest(target)
                req = man["boot_requirements"]
                self.assertEqual((req["cpu_isa_level"], [r["mode"] for r in req["modes"]], req["ncpus_verified"]), (level, modes, counts))
                self.assertEqual((self.shape(req), bootreq.faults(man)), ([], []))

    def test_values_of_the_record(self):
        rows = {r["mode"]: r for r in manifest("uml-smp")["boot_requirements"]["modes"]}
        self.assertEqual(rows["uml-seccomp"]["ncpus_verified"], [2, 4])
        self.assertEqual((rows["uml-ptrace"]["ncpus_max"], rows["uml-seccomp"]["ncpus_max"]), (1, 8))
        self.assertEqual((rows["uml-ptrace"]["needs"], rows["uml-seccomp"]["needs"]), (["ptrace"], ["seccomp-filter"]))
        self.assertEqual((rows["uml-ptrace"]["cmdline"], rows["uml-seccomp"]["cmdline"]), (["seccomp=off"], ["seccomp=on"]))
        # No sandbox on the host of the check: not known, which is not false.
        self.assertIsNone(rows["uml-ptrace"]["gvisor"])
        row = manifest("uml-inproc")["boot_requirements"]["modes"][0]
        self.assertEqual((row["cpu_flags"], row["gvisor"], row["host_tasks"]), (["fsgsbase", "xsave"], False, "process-cpu"))
        self.assertEqual(manifest("pvm-guest")["boot_requirements"]["modes"][0]["virtio"], ["pci", "mmio"])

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
            "a UML mode that no boot proved": ("uml", {"record": "boot uml-ptrace 1\n" + STUB}, "uml-seccomp"),
            "a UML mode with no refusal": ("uml", {"record": ptrace}, "no refusal"),
            "a refusal that nothing needs": ("uml", {"record": ptrace + STUB.replace("fail", "ok")}, "has a boot, needs"),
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

    def test_static_pie_is_static(self):
        self.assertEqual(manifest("uml", image=elf([(2, struct.pack("<QQQQ", 5, 1, 0, 0))]))["linking"], "static")

    def test_no_record_no_field(self):
        with tempfile.TemporaryDirectory() as d:
            write(os.path.join(d, "linux"), b"x")
            write(os.path.join(d, "config"), "")
            env = {k: v for k, v in os.environ.items() if k != "BOOT_RECORD"}
            subprocess.run([sys.executable, "-I", os.path.join(LINUX, "artifact.py"), d, "uml", "t", "um", "linux", "static"],
                           env=env, check=True)
            with open(os.path.join(d, "artifact.json"), encoding="utf-8") as f:
                self.assertNotIn("boot_requirements", json.load(f))

    def test_contradictions(self):
        def row(i, **kw):
            return lambda r: r["modes"][i].update(kw)
        table = {
            "a level of another arch": lambda r: r.update(cpu_isa_level="armv8-a"),
            "an unknown level": lambda r: r.update(cpu_isa_level="unknown"),
            "an unknown field": lambda r: r.update(extra=1),
            "a missing field": lambda r: r.pop("static_release_compliant"),
            "static is a word": lambda r: r.update(static_release_compliant="true"),
            "static is false": lambda r: r.update(static_release_compliant=False),
            "no mode": lambda r: r.update(modes=[]),
            "another default": lambda r: r.update(mode="uml-seccomp"),
            "another grade of the default": lambda r: r.update(isolation_grade="untrusted"),
            "other counts of the default": lambda r: r.update(ncpus_verified=[]),
            "a mode twice": lambda r: r["modes"].append(copy.deepcopy(r["modes"][0])),
            "a mode of a VM": row(1, mode="kvm-guest"),
            "a boundary that is none": row(1, isolation_grade="untrusted"),
            "counts that fall": row(1, ncpus_verified=[4, 2]),
            "a count twice": row(1, ncpus_verified=[2, 2]),
            "a count of zero": row(1, ncpus_verified=[0]),
            "a count that is true": row(1, ncpus_verified=[True]),
            "a count above the most": row(1, ncpus_verified=[9]),
            "a most above vcpus_max": row(1, ncpus_max=9),
            "ptrace with SMP": row(0, ncpus_max=8),
            "words of another mode": row(1, cmdline=["seccomp=off"]),
            "an unknown need": row(1, needs=["seccomp"]),
            "the need of a VM": row(1, needs=["kvm"]),
            "no need": row(1, needs=[]),
            "gvisor is a word": row(1, gvisor="no"),
            "no host_tasks": row(1, host_tasks=None),
            "virtio of a UML mode": row(1, virtio=["pci"]),
            "an unknown field of a mode": row(1, extra=1),
        }
        good = manifest("uml-smp")
        for name, edit in table.items():
            with self.subTest(name):
                man = copy.deepcopy(good)
                edit(man["boot_requirements"])
                self.shape(man["boot_requirements"])
                self.assertTrue(bootreq.faults(man))
        for name, extra in {"an image": {"kind": "image"}, "a build": {"version": "1"}, "LKL": {"arch": "lkl"}}.items():
            with self.subTest(name):
                self.assertTrue(bootreq.faults(dict(good, **extra)))
        vm = manifest("native-x86_64")
        for name, edit in {"kvm that needs nothing": row(1, needs=[]), "a guest with no virtio": row(2, virtio=[]),
                           "a host with virtio": row(0, virtio=["pci"]), "gvisor of a VM": row(2, gvisor=True)}.items():
            with self.subTest(name):
                man = copy.deepcopy(vm)
                edit(man["boot_requirements"])
                self.assertTrue(bootreq.faults(man))

    def test_the_needs_of_the_schema_are_those_of_the_check(self):
        with open(os.path.join(LINUX, "boot", "hostneeds.c"), encoding="utf-8") as f:
            tested = set(re.findall(r'^\t\{ "([a-z-]+)", SYS_', f.read(), re.M))
        words = set(SCHEMA["$defs"]["entry"]["properties"]["needs"]["items"]["enum"])
        self.assertEqual(tested, words - {"kvm", "kvm-pvm"})
        self.assertTrue(tested)

    def test_a_release(self):
        """--verify over the assets that release-assets.sh makes."""
        with tempfile.TemporaryDirectory() as d:
            for t in ("uml", "uml-inproc", "pvm-guest"):
                self.assertEqual(make(d, t)[0], 0)
                os.makedirs(os.path.join(d, "in"), exist_ok=True)
                os.rename(os.path.join(d, t), os.path.join(d, "in", "kernel-" + t))
            out = os.path.join(d, "out")
            assets = [os.path.join(os.path.dirname(LINUX), "release-assets.sh"), os.path.join(d, "in"), out]
            subprocess.run(assets, check=True, stdout=subprocess.DEVNULL)
            self.assertEqual(bootreq.verify(out), (["pvm-guest-artifact.json", "uml-artifact.json", "uml-inproc-artifact.json"], []))
            path = os.path.join(out, "uml-artifact.json")
            with open(path, encoding="utf-8") as f:
                good = json.load(f)
            edits = {
                "one manifest without the field": lambda m: m.pop("boot_requirements"),
                "the modes are not those of the .config": lambda m: m["boot_requirements"]["modes"].pop(),
                "the flags are not those of the program": lambda m: m["boot_requirements"]["modes"][0].update(cpu_flags=["avx2"]),
            }
            for name, edit in edits.items():
                with self.subTest(name):
                    man = copy.deepcopy(good)
                    edit(man)
                    write(path, json.dumps(man))
                    self.assertEqual(len(bootreq.verify(out)[1]), 1)
            # A release before T-085: no kernel has the field.
            for t in ("uml", "uml-inproc", "pvm-guest"):
                p = os.path.join(out, f"{t}-artifact.json")
                man = dict(good, target=t)
                man.pop("boot_requirements")
                write(p, json.dumps(man))
            self.assertEqual(bootreq.verify(out), ([], []))
            # One kernel without the field stops the release.
            p = os.path.join(d, "in", "kernel-uml", "artifact.json")
            write(p, json.dumps(man))
            self.assertNotEqual(subprocess.run(assets, check=False, capture_output=True).returncode, 0)


if __name__ == "__main__":
    unittest.main()
