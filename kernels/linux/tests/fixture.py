# SPDX-License-Identifier: 0BSD
"""Kernel outputs with a boot record, for the table tests of the manifests."""

import hashlib
import json
import os
import struct
import subprocess
import sys

LINUX = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
V1 = "".join(f"CONFIG_X86_REQUIRED_FEATURE_{x}=y\n" for x in ("ALWAYS", "CX8", "CMOV", "FXSR", "XMM2", "LM"))
SMP = "CONFIG_SMP=y\nCONFIG_NR_CPUS=8\n"
VIRTIO = SMP + "CONFIG_VIRTIO_PCI=y\n"
STUB = "refused uml-ptrace ptrace fail\nrefused uml-ptrace memfd ok\nrefused uml-seccomp seccomp-filter fail\n"
# target: arch, boot image, .config, compiler words, record, other files.
TARGETS = {
    "uml": ("um", "linux", "", "", "boot uml-ptrace 1\nrefused uml-ptrace ptrace fail\nrefused uml-ptrace memfd ok\ngvisor uml-ptrace fail\n", ()),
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
    "pvm-host": ("x86", "bzImage", V1 + VIRTIO + "CONFIG_KVM_GUEST=y\n", " -march=x86-64", "boot tcg-guest 2\n", ("linux-image-z.deb",)),
    "lkl": ("lkl", "liblkl.a", "", "", "", ("headers.tar.gz",)),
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
               HOST_NOTES=os.path.join(LINUX, "targets", "pvm-host.host.json") if target == "pvm-host" else "",
               KERNEL_MARCH=words if march is None else march)
    p = subprocess.run([sys.executable, "-I", os.path.join(LINUX, "artifact.py"), out, target, "test", arch, boot,
                        "static" if arch in ("um", "lkl") else "none"], env=env, capture_output=True, text=True, check=False)
    path = os.path.join(out, "artifact.json")
    man = None
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            man = json.load(f)
    return p.returncode, man, p.stderr


