#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Put the feature layers of the systems into the assets of a release.

    release-assets.py DL ASSETS

DL has the artifacts of images.yml: image-SYSTEM-features-arm64 has the layers, the
selections and the root that they were made from (ci.sh). ASSETS has the images already.
A layer fits only one root, so a features job makes the image of its system again, and
this tool stops when that image is not the very one of the release. Each layer that a
selection names must be there with its SHA-256.
Exit codes: 0 done, 1 a file is missing or does not fit, 64 usage.
"""
import hashlib
import json
from pathlib import Path
import shutil
import sys


def digest(path):
    with open(path, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def collect(source, assets):
    """The faults of one artifact; its files are in `assets` when there is none."""
    files = [p for p in sorted(source.iterdir()) if p.name != "SHA256SUMS"]
    selections = [p for p in files if p.name.endswith(".json") and not p.name.endswith(".kwroot.json")]
    roots = [p for p in files if p.name.endswith(".kwroot.json")]
    if len(roots) != 1 or not selections:
        return [f"{source}: {len(roots)} images and {len(selections)} selections"]
    faults = []
    for path in files:
        if ".kwroot." in path.name and not (assets / path.name).is_file():
            faults.append(f"{path.name}: the release does not have the image of these layers")
        elif (assets / path.name).is_file() and digest(assets / path.name) != digest(path):
            faults.append(f"{path.name}: other bytes than the file of the release")
    image = json.loads(roots[0].read_text())["root"]["id"]
    for path in selections:
        about = json.loads(path.read_text())
        if not image.endswith("-" + about["base"][:16]):
            faults.append(f"{path.name}: made from the root {about['base'][:16]}, not from {image}")
        for layer in about["layers"]:
            file = source / f"{layer['name']}.erofs"
            if not file.is_file() or digest(file) != layer["sha256"]:
                faults.append(f"{path.name}: {file.name} is not the layer that it names")
    for path in files if not faults else []:
        if not (assets / path.name).is_file():
            shutil.copyfile(path, assets / path.name)
    return faults


def main(argv):
    if len(argv) != 3:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    faults = []
    for source in sorted(Path(argv[1]).glob("image-*-features-arm64")):
        found = collect(source, Path(argv[2]))
        print(f"release-assets.py: {source.name}: {'does not fit' if found else 'done'}")
        faults += found
    for fault in faults:
        print(f"release-assets.py: {fault}", file=sys.stderr)
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
