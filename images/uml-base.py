#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Prepare or check a read-only UML backing image from verified release inputs."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

HEX = r"[0-9a-f]{64}"
IMAGE = r"(?:agent-box(?:-dev)?|host)-(?:amd64|arm64)"
META_LIMIT = 2 << 20


class Fault(ValueError):
    pass


def regular(path):
    """Do not block on a FIFO or follow a final symlink."""
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    if not stat.S_ISREG(os.fstat(fd).st_mode):
        os.close(fd)
        raise Fault(f"{path.name}: not a regular file")
    return os.fdopen(fd, "rb")


def bounded(f):
    raw = f.read(META_LIMIT + 1)
    if len(raw) > META_LIMIT:
        raise Fault("release metadata is too large")
    return raw


def unique(rows, label):
    if len(rows) != 1:
        raise Fault(f"expected exactly one {label}")
    return rows[0]


def keys(pairs):
    doc = dict(pairs)
    if len(doc) != len(pairs):
        raise Fault("duplicate manifest key")
    return doc


def file_id(f):
    s = os.fstat(f.fileno())
    return s.st_dev, s.st_ino


def entry(doc, role, name):
    rows = doc.get("files")
    if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows):
        raise Fault("invalid manifest file list")
    row = unique([r for r in rows if r.get("role") == role or r.get("asset") == name], role)
    if (row.get("role") != role or row.get("asset") != name
            or type(row.get("size")) is not int or row["size"] <= 0
            or not isinstance(row.get("sha256"), str) or not re.fullmatch(HEX, row["sha256"])):
        raise Fault(f"invalid {role} entry")
    return row


def check_meta(args):
    match = re.fullmatch(rf"({IMAGE})-artifact\.json", args.manifest.name)
    if not match or not re.fullmatch(HEX, args.manifest_sha256):
        raise Fault("expected an IMAGE-ARCH-artifact.json and its trusted sha256")
    iid = match[1]
    with regular(args.manifest) as f:
        raw = bounded(f)
        seen = {file_id(f)}
    if hashlib.sha256(raw).hexdigest() != args.manifest_sha256:
        raise Fault("manifest does not match the trusted sha256")
    doc = json.loads(raw, object_pairs_hook=keys)
    profile, arch = iid.rsplit("-", 1)
    if (not isinstance(doc, dict) or doc.get("schema") != "podos-artifact-1"
            or doc.get("kind") != "image" or doc.get("target") != profile
            or doc.get("arch") != arch or not isinstance(doc.get("release"), str)
            or not doc["release"]):
        raise Fault("manifest does not name this image and architecture")
    info = entry(doc, "buildinfo", iid + ".BUILDINFO.txt")
    packed = entry(doc, "ext4_zst", iid + ".ext4.zst")
    with regular(args.manifest.with_name(info["asset"])) as f:
        raw = bounded(f)
        seen.add(file_id(f))
    if len(raw) != info["size"] or hashlib.sha256(raw).hexdigest() != info["sha256"]:
        raise Fault("BUILDINFO does not match the manifest")
    lines = raw.decode("utf-8").splitlines()
    header = unique([s for s in lines if s.startswith("image ")], "image line")
    digest = unique([s for s in lines if s.startswith("ext4 (decompressed)")], "ext4 digest line")
    hm = re.fullmatch(rf"image {re.escape(iid)}: [^\n]+, SOURCE_DATE_EPOCH ([0-9]{{1,10}})", header)
    dm = re.fullmatch(rf"ext4 \(decompressed\) sha256 ({HEX}); .+", digest)
    if not hm or not dm or int(hm[1]) > 0xffffffff:
        raise Fault("invalid image, ext4 sha256 or canonical mtime in BUILDINFO")
    return doc["release"], packed, dm[1], int(hm[1]), seen


def check_base(f, digest, epoch):
    s = os.fstat(f.fileno())
    if s.st_size == 0 or s.st_mode & 0o222 or s.st_mtime_ns != epoch * 10**9:
        raise Fault("base must be nonempty, read-only and have the exact release mtime")
    if hashlib.file_digest(f, "sha256").hexdigest() != digest:
        raise Fault("decompressed base does not match BUILDINFO")
    return s.st_size


def run(args):
    release, packed, digest, epoch, seen = check_meta(args)
    report = {"release": release, "manifest_sha256": args.manifest_sha256,
              "ext4_sha256": digest, "mtime": epoch}
    data = None
    if args.data_disk:
        with regular(args.data_disk) as f:
            data = file_id(f)
            size = os.fstat(f.fileno()).st_size
        try:
            archive = args.manifest.with_name(packed["asset"]).stat()
        except FileNotFoundError:
            pass  # verify does not require a copy of the compressed image
        else:
            seen.add((archive.st_dev, archive.st_ino))
        if size == 0 or data in seen:
            raise Fault("data disk must be a distinct nonempty regular file")
        report["data_disk"] = {"slot": "ubd1", "size": size}

    if args.mode == "verify":
        with regular(args.base) as f:
            if file_id(f) == data:
                raise Fault("data disk is the base")
            report["size"] = check_base(f, digest, epoch)
    else:
        if os.path.lexists(args.base):
            raise Fault("destination exists; use verify to check it")
        with regular(args.manifest.with_name(packed["asset"])) as src:
            if file_id(src) == data:
                raise Fault("data disk is the compressed base")
            if (os.fstat(src.fileno()).st_size != packed["size"]
                    or hashlib.file_digest(src, "sha256").hexdigest() != packed["sha256"]):
                raise Fault("compressed image does not match the manifest")
            src.seek(0)
            with tempfile.NamedTemporaryFile(dir=args.base.parent, prefix=".uml-base-") as stage:
                subprocess.run(["zstd", "-q", "-d", "-c", "--sparse"], stdin=src,
                               stdout=stage, check=True)
                stage.seek(0)
                os.fchmod(stage.fileno(), 0o444)
                os.utime(stage.fileno(), ns=(epoch * 10**9,) * 2)
                report["size"] = check_base(stage, digest, epoch)
                os.fsync(stage.fileno())
                # Publish only after verification. link() never replaces a name.
                os.link(stage.name, args.base)
    print(json.dumps(report, sort_keys=True))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("mode", choices=("prepare", "verify"))
    p.add_argument("manifest", type=Path)
    p.add_argument("base", type=Path)
    p.add_argument("--manifest-sha256", required=True,
                   help="digest from the authenticated release SHA256SUMS")
    p.add_argument("--data-disk", type=Path,
                   help="optional separate regular data file; check its identity, not its contents")
    try:
        run(p.parse_args())
    except (ValueError, OSError, subprocess.CalledProcessError) as e:
        p.exit(1, f"uml-base: {e}\n")


if __name__ == "__main__":
    main()
