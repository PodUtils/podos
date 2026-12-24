#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write set.json: one description of a set of files that start together, so
that a host has no name and no number of them in its code.

    describe.py OUT.json unkernel-artifact.json KWROOT.json [GOLDEN.json...] [--checks DIR] [--packs DIR]

The parts come from kernels/unkernel/artifact.py, images/web/kwroot.sh and
images/web/golden.mjs. `profiles` lists what a host can start: the guest
CPU, the image, the variant of the kernel with its memory width, and the
memory, the CPUs and the restore ABI of each golden snapshot. A start with
other values is a cold boot. DIR has packs of guest code that is translated
ahead of time, each NAME.wasm with a NAME.json of its maker (sha256, size and
the ids that must fit the kernel). A pack only makes programs faster: a host
loads it on demand and never waits for it.
DIR of --checks has results of system/run.mjs (--json). `profiles` has each
form of a machine that passed all its checks in a browser with exactly this
kernel and image: the CPUs, the memory, the width of its addresses, and
whether the checks of saves are among them. A host chooses one by the PC. The file names are labels: a host knows a file by
its SHA-256. Exit codes: 0 written, 1 the parts do not fit, 64 usage.
"""
import hashlib
import json
import os
import sys


def main(argv):
    packdir = None
    if len(argv) > 2 and argv[-2] == "--packs":
        packdir, argv = argv[-1], argv[:-2]
    checkdir = None
    if len(argv) > 2 and argv[-2] == "--checks":
        checkdir, argv = argv[-1], argv[:-2]
    if len(argv) < 4:
        print("usage: describe.py OUT.json unkernel-artifact.json KWROOT.json [GOLDEN.json...] [--checks DIR] [--packs DIR]", file=sys.stderr)
        return 64
    docs = []
    for p in argv[2:]:
        with open(p, encoding="utf-8") as f:
            docs.append(json.load(f))
    kernel, machine, golden = docs[0], docs[1], docs[2:]
    faults = []
    if kernel.get("engine") != machine.get("engine") or kernel.get("arch") != machine.get("arch"):
        faults.append("the kernel and the image are for another engine or guest CPU")
    by_sum = {v["sha256"]: v for v in kernel["variants"]}
    copies = []
    for path, g in zip(argv[4:], golden):
        v = by_sum.get(g["kernel"]["sha256"])
        if v is None or g["image"]["sha256"] != machine["root"]["sha256"]:
            faults.append(f"{path} is of another kernel or image")
            continue
        files = {}
        for role in ("snapshot", "disk"):
            p = os.path.join(os.path.dirname(path), g[role])
            with open(p, "rb") as f:
                files[role] = {"asset": g[role], "size": os.path.getsize(p), "sha256": hashlib.sha256(f.read()).hexdigest()}
        copies.append({"kernel": v["name"], "memory_mib": g["memoryMiB"], "cpus": g["cpus"], "devices": g["devices"],
                       "restore_abi": g["restore_abi"], "sdk_state": g["sdk_state"], **files})
    packs = []
    for n in sorted(os.listdir(packdir)) if packdir else []:
        if not n.endswith(".wasm"):
            continue
        p = os.path.join(packdir, n)
        with open(p[:-5] + ".json", encoding="utf-8") as f:
            about = json.load(f)
        with open(p, "rb") as f:
            total = hashlib.sha256(f.read()).hexdigest()
        if about.get("sha256") != total:
            faults.append(f"{n} is not the pack of its description")
        packs.append({"asset": n, "size": os.path.getsize(p), "sha256": total, "role": "on-demand", "about": about})
    profiles = {}
    for where, _, names in os.walk(checkdir) if checkdir else []:
        for n in sorted(names):
            if not n.endswith(".json"):
                continue
            with open(os.path.join(where, n), encoding="utf-8") as f:
                run = json.load(f)
            v = by_sum.get(run.get("bundle_sha256"))
            if v is None or run.get("image_sha256") != machine["root"]["sha256"]:
                faults.append(f"{n} is of another kernel or image")
            elif run["host"].startswith("Chrome"):
                key = (v["name"], run["cpus"], run["mem"])
                profiles.setdefault(key, []).extend(run["checks"])
    profiles = [{"kernel": k, "cpus": c, "memoryMiB": m, "memory64": k == "wasm64",
                 "saves": any(x["id"] in ("g4", "13") for x in done), "checks": sorted({x["id"] for x in done})}
                for (k, c, m), done in sorted(profiles.items()) if all(x["state"] in ("pass", "limit") for x in done)]
    if faults:
        for f in faults:
            print(f"describe.py: {f}", file=sys.stderr)
        return 1
    doc = {"schema": "podos-set-1", "engine": machine["engine"], "guest_cpu": machine["arch"], "linux": kernel["linux"],
           "kernel": {"release": kernel["release"], "abilities": kernel.get("abilities", [])},
           "kernels": kernel["variants"], "machine": machine, "golden": copies, "packs": packs, "profiles": profiles,
           "default": {"kernel": "wasm32", "memory_mib": 512, "cpus": 1}}
    with open(argv[1], "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1)
        f.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
