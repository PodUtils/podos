#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write the manifest (artifact.json) of one kernel target (build.sh dist).

    artifact.py OUT TARGET RELEASE KARCH BOOT_IMAGE LINKING [DESCRIPTION]

OUT is the output directory of the target; its .config copy is OUT/config.
Each file gets a role and the name of its release asset
(kernels/release-assets.sh: TARGET-NAME, a .deb keeps its name). Roles:
kernel (the boot image), kernel_elf (a vmlinux beside it), kconfig,
package (a .deb), modules_builtin (the names of what is built in, for modprobe
in the guest), buildinfo, bench (the numbers of the UML boot
check); for LKL library (liblkl.a) and headers.
LINKING is "static" for code that runs on the host (a UML binary, LKL)
and "none" for a kernel image.
With HOST_NOTES (the environment) naming a JSON object
(targets/TARGET.host.json), the manifest holds it as host_notes: the command
line and module constraints of a host kernel; its cpu_features go into
cpu_flags of the mode host. A kernel needs BOOT_RECORD, the record of the boot
checks (boot/record.sh), BOOT_BUILT, the image that they booted, and
KERNEL_MARCH, the CPU words of the compiler, for boot_requirements
(bootreq.py). LKL (the ARCH lkl) is a library and has none.
Exit codes: 0 written, 1 an input is missing or wrong, 64 usage.
"""

import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bootreq  # noqa: E402  (python3 -I leaves this directory out)


def die(msg, code=1):
    print(f"artifact.py: {msg}", file=sys.stderr)
    sys.exit(code)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def role(name, boot):
    if name.endswith(".a"):
        return "library"
    if name == "headers.tar.gz":
        return "headers"
    if name == boot:
        return "kernel"
    if name == "vmlinux":
        return "kernel_elf"
    if name == "config":
        return "kconfig"
    if name == "BUILDINFO.txt":
        return "buildinfo"
    if name == "bench.txt":
        return "bench"
    if name.startswith("modules.builtin"):
        return "modules_builtin"
    if name.endswith(".deb"):
        return "package"
    return None


def main(argv):
    if len(argv) not in (7, 8):
        die("usage: artifact.py OUT TARGET RELEASE KARCH BOOT_IMAGE LINKING [DESCRIPTION]", 64)
    out, target, release, karch, boot, linking = argv[1:7]
    desc = argv[7] if len(argv) == 8 else ""
    if linking not in ("static", "none"):
        die(f"LINKING must be static or none, not {linking!r}")
    if not os.path.isfile(os.path.join(out, boot)):
        die(f"no boot image {boot} in {out}")
    conf = bootreq.kconfig(os.path.join(out, "config"))
    files = []
    for name in sorted(os.listdir(out)):
        path = os.path.join(out, name)
        r = role(name, boot)
        if r is None or not os.path.isfile(path):
            continue
        asset = name if name.endswith(".deb") else f"{target}-{name}"
        files.append({"role": r, "asset": asset, "size": os.path.getsize(path), "sha256": sha256(path)})
    doc = {
        "schema": "podos-artifact-2",
        "kind": "library" if karch == "lkl" else "kernel",
        "target": target,
        "description": desc,
        "release": release,
        "arch": karch,
        "linking": linking,
        "tuning": {
            "hz": int(conf.get("CONFIG_HZ", "0")),
            "tcp_cc": conf.get("CONFIG_DEFAULT_TCP_CONG", ""),
            "zswap_compressor": conf.get("CONFIG_ZSWAP_COMPRESSOR_DEFAULT", ""),
            "zswap_default_on": conf.get("CONFIG_ZSWAP_DEFAULT_ON") == "y",
        },
        "files": files,
    }
    host_flags = []
    notes = os.environ.get("HOST_NOTES", "")
    if notes:
        try:
            with open(notes, encoding="utf-8") as f:
                doc["host_notes"] = json.load(f)
        except (OSError, ValueError) as e:
            die(f"cannot read the host notes {notes}: {e}")
        if not isinstance(doc["host_notes"], dict):
            die(f"the host notes {notes} are not a JSON object")
        host_flags = doc["host_notes"].pop("cpu_features", [])
    try:
        if doc["kind"] == "kernel":
            record = os.environ.get("BOOT_RECORD", "")
            if not os.path.isfile(record):
                die(f"no boot record {record or '(BOOT_RECORD)'}: run the boot step first")
            built = {"record": record, "sha256": sha256(os.environ.get("BOOT_BUILT", "")), "host_flags": host_flags}
            doc["boot_requirements"] = bootreq.derive(doc, conf, os.path.join(out, boot), built,
                                                      os.environ.get("KERNEL_MARCH", "").split())
        bad = bootreq.faults(doc)
    except (bootreq.Fault, OSError) as e:
        bad = [str(e)]
    if bad:
        die("; ".join(bad))
    with open(os.path.join(out, "artifact.json.tmp"), "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1, sort_keys=True)
        f.write("\n")
    os.replace(os.path.join(out, "artifact.json.tmp"), os.path.join(out, "artifact.json"))


if __name__ == "__main__":
    main(sys.argv)
