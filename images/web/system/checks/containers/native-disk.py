#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Build an offline Alpine or Arch package disk from a local package mirror."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def build(system, mirror, output):
    here = Path(__file__).resolve().parent
    lock = here.parents[3] / "systems" / system / "features.lock"
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        stage = Path(tmp) / "files"
        packages = 0
        for row in lock.read_text().splitlines():
            digest, *_, name = row.split()
            source = mirror / name
            if not source.is_file():
                continue
            dest = stage / "mirror" / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, dest)
            with dest.open("rb") as archive:
                if hashlib.file_digest(archive, "sha256").hexdigest() != digest:
                    raise ValueError(f"wrong digest for {name}")
            if system == "arch":
                shutil.copyfile(str(source) + ".sig", str(dest) + ".sig")
            packages += 1
        if not packages:
            raise ValueError("the mirror contains no locked packages")
        indexes = (["main/aarch64/APKINDEX.tar.gz", "community/aarch64/APKINDEX.tar.gz"]
                   if system == "alpine" else [f"{name}/{name}.db" for name in ("core", "extra", "alarm")])
        for name in indexes:
            dest = stage / "mirror" / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(mirror / name, dest)
            if (mirror / (name + ".sig")).is_file():
                shutil.copyfile(mirror / (name + ".sig"), str(dest) + ".sig")
        if system == "arch":
            subprocess.run([here.parents[3] / "systems/features/docker/arch-rootless.sh",
                            stage / "dockerd-rootless"], check=True)
        subprocess.run([here / "fixtures.sh", stage], check=True)
        size = int(subprocess.check_output(["du", "-sk", stage]).split()[0])
        disk = Path(tmp) / "fixtures.ext4"
        with disk.open("xb") as file:
            file.truncate(size * 1280 + 32 * 1024 ** 2)
        subprocess.run(["mkfs.ext4", "-q", "-F", "-L", "webpkgs", "-d", stage, disk], check=True)
        os.link(disk, output)
        print(f"Wrote {output} with {packages} verified packages")


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in ("alpine", "arch"):
        sys.exit("usage: native-disk.py alpine|arch MIRROR NEW.ext4")
    build(sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]))
