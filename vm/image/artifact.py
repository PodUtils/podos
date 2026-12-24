#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write ID-artifact.json, the manifest of the VM image (schema
podos-artifact-1, kind vm_image): the role, the size and the SHA-256 of each
file, and what a host needs to check the disk after it unpacks it.

    artifact.py DIR ID EPOCH        (EXT4_SUM and EXT4_SIZE in the environment)

Exit codes: 0 written, 1 an input is missing, 64 usage.
"""

import hashlib
import json
import os
import re
import sys

ROLES = {".ext4.zst": "ext4_zst", ".packages.txt": "packages", ".BUILDINFO.txt": "buildinfo"}


def seed_version():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "files/usr/lib/podos/vm-seed")
    with open(path, encoding="utf-8") as f:
        return int(re.search(r"^VERSION=(\d+)\b", f.read(), re.M).group(1))


def main(argv):
    if len(argv) != 4:
        print("usage: artifact.py DIR ID EPOCH", file=sys.stderr)
        return 64
    d, name, epoch = argv[1], argv[2], int(argv[3])
    files = []
    for suffix, role in ROLES.items():
        path = os.path.join(d, name + suffix)
        if not os.path.isfile(path):
            print(f"artifact.py: no {path}", file=sys.stderr)
            return 1
        with open(path, "rb") as f:
            files.append({"role": role, "asset": name + suffix, "size": os.path.getsize(path),
                          "sha256": hashlib.file_digest(f, "sha256").hexdigest()})
    doc = {
        "schema": "podos-artifact-1", "kind": "vm_image", "target": name, "arch": "amd64",
        "description": "Ubuntu 24.04 server: the root disk of a VM that is an ordinary process (vm/README.md)",
        "ext4": {"sha256": os.environ["EXT4_SUM"], "size": int(os.environ["EXT4_SIZE"]), "mtime": epoch,
                 "label": "podos-vm", "unpack": "zstd -d --long=27"},
        # VERSION of files/usr/lib/podos/vm-seed (vm/SEED.md).
        "seed": {"version": seed_version(), "words": ["podos.hostseed", "podos-vm.seed", "colab.seed"]},
        "files": files,
    }
    with open(os.path.join(d, name + "-artifact.json"), "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1, sort_keys=True)
        f.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
