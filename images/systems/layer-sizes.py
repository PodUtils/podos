#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Print transfer size and file bytes for each disk in one selection."""
import json
from pathlib import Path
import sys
import tarfile


def sizes(selection, boot):
    layers = json.loads(selection.read_text())["layers"]
    first = {p.strip().removeprefix("/") for p in boot.read_text().splitlines() if p.strip() and not p.startswith("#")}
    print("layer\terofs_bytes\tfile_bytes\tdocument_bytes\tlocale_bytes\tboot_list_bytes")
    for layer in layers:
        name = layer["name"]
        image = selection.parent / f"{name}.erofs"
        total = docs = locales = start = 0
        with tarfile.open(selection.parent / f"{name}.tar") as archive:
            for entry in archive:
                if not entry.isfile():
                    continue
                path = entry.name.removeprefix("./")
                total += entry.size
                if path.startswith(("usr/share/doc/", "usr/share/man/", "usr/share/info/")):
                    docs += entry.size
                if path.startswith(("usr/share/locale/", "usr/lib/locale/")):
                    locales += entry.size
                if path in first:
                    start += entry.size
        print(name, image.stat().st_size, total, docs, locales, start if first else "unrecorded", sep="\t")


if __name__ == "__main__":
    sizes(Path(sys.argv[1]), Path(sys.argv[2]))
