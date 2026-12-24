#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write unkernel-artifact.json (schema podos-artifact-2, kind wasm_bundle) for the unkernel
bundle: what a host must know to choose a kernel.

    artifact.py OUT

OUT holds the files of kernels/unkernel/build.sh dist. Each entry of
`variants` is one bundle: the width of its memory, the most memory (null: the
limit of the browser), and the most CPUs. A bundle has the kernel for one CPU
and the kernel for more, and the host gives the count at the start.
`abilities` has what this kernel can do and an older one cannot, as words for a
host. Each word comes from a line "Ability: WORD" in the message of a patch of
the series, so a kernel without the patch does not have it.
`host_abi` is the number that the SDK must have (js/core/host-abi.ts of the
SDK in unkernel-sdk.tar.gz, and a section of each bundle).
Exit codes: 0 written, 1 an input is missing or wrong, 64 usage.
"""
import hashlib
import json
import os
import re
import sys

VARIANTS = (("wasm32", "unkernel.wasm", 32, 4096), ("wasm64", "unkernel64.wasm", 64, None))
ROLES = {"config-up": "kconfig", "config-smp": "kconfig_smp", "BUILDINFO.txt": "buildinfo", "smoke.txt": "smoke",
         "distros.json": "distros", "unkernel-sdk.tar.gz": "sdk"}


def entry(out, name, role):
    path = os.path.join(out, name)
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while block := f.read(1 << 20):
            h.update(block)
    # The names of the assets of a release (kernels/release-assets.sh).
    asset = f"unkernel-{name}" if name.startswith("config-") or name in ("BUILDINFO.txt", "smoke.txt") else name
    return {"role": role, "asset": asset, "size": os.path.getsize(path), "sha256": h.hexdigest()}


def abilities():
    words, base = set(), os.path.join(os.path.dirname(os.path.abspath(__file__)), "patches")
    for where, _, names in os.walk(base):
        for n in names:
            if n.endswith(".patch"):
                with open(os.path.join(where, n), encoding="utf-8") as f:
                    words.update(re.findall(r"^Ability: ([a-z0-9-]+)$", f.read().split("\n---\n")[0], re.M))
    return sorted(words)


def host_abi(out):
    abis = set()
    for _, asset, _, _ in VARIANTS:
        with open(os.path.join(out, asset), "rb") as f:
            abis.add(int(re.search(rb"unkernel\.hostabi(\d+)", f.read()).group(1)))
    (abi,) = abis
    return abi


def main(argv):
    if len(argv) != 2 or not os.path.isdir(argv[1]):
        print("usage: artifact.py OUT", file=sys.stderr)
        return 64
    out = argv[1]
    try:
        with open(os.path.join(out, "config-smp"), encoding="utf-8") as f:
            smp = f.read()
        cpus = int(re.search(r"^CONFIG_NR_CPUS=(\d+)$", smp, re.M).group(1))
        linux = re.search(r"^# Linux/wasm (\S+) Kernel Configuration$", smp, re.M).group(1)
        release = linux + re.search(r'^CONFIG_LOCALVERSION="(.*)"$', smp, re.M).group(1)
        files, variants = [], []
        for name, asset, bits, most in VARIANTS:
            e = entry(out, asset, "kernel" if bits == 32 else f"kernel_{name}")
            files.append(e)
            variants.append({"name": name, "asset": asset, "sha256": e["sha256"], "size": e["size"],
                             "address_bits": bits, "memory_mib_max": most, "cpus_max": cpus})
        for n in sorted(os.listdir(out)):
            if n in ROLES:
                files.append(entry(out, n, ROLES[n]))
            elif n.endswith(".erofs"):
                files.append(entry(out, n, "distro_image"))
        abi = host_abi(out)
    except (OSError, AttributeError, ValueError) as e:
        print(f"artifact.py: {out}: a file is missing or wrong: {e}", file=sys.stderr)
        return 1
    doc = {"schema": "podos-artifact-2", "kind": "wasm_bundle", "target": "unkernel", "release": release, "linking": "none",
           "description": "Linux as WebAssembly with the kwemu CPU", "engine": "unkernel", "arch": "arm64",
           "linux": linux, "vcpus_max": cpus, "host_abi": abi, "abilities": abilities(), "variants": variants, "files": files}
    path = os.path.join(out, "unkernel-artifact.json")
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1, sort_keys=True)
        f.write("\n")
    os.replace(path + ".tmp", path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
