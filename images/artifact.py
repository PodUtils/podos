#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write the manifest of each image in a directory of release assets:
IMAGE-ARCH-artifact.json, schema podos-artifact-2, kind image
(kernels/README.md, "The manifest of each image").

    artifact.py DIR RELEASE [--ghcr REPO]

DIR holds the files of images/build.sh (step dist) of each image and the
rung lines of the release (IMAGE-ARCH-RUNG.json of images/boot/check.sh,
IMAGE-ARCH-erofs-TARGET.txt of kernels/linux/boot/erofs-check.sh).
Roles of a file: oci_archive, erofs, ext4_zst, packages, buildinfo, rung;
web-arm64 also has erofs_kwroot and kwroot_descriptor (the root image of the
unkernel bundle, images/web/kwroot.sh).
The OCI manifest digest comes from index.json of the OCI archive and must
equal the "OCI manifest" line of the BUILDINFO, which also gives "ext4": the
SHA-256, the size and the mtime of the unpacked ext4 image. With --ghcr, the manifest
names the tag of the architecture that release.yml pushes to REPO
(skopeo copy --preserve-digests keeps the digest). The digest of the
index of both architectures is not known here: release.yml makes it
after the release. The EROFS algorithms come from the superblock.
Exit codes: 0 written, 1 an input is missing or wrong, 64 usage.
"""

import hashlib
import json
import os
import re
import struct
import sys
import tarfile

ARCHS = ("amd64", "arm64")
# IMAGE -> (trust class, description, ghcr name, tag prefix).
IMAGES = {
    "agent-box": ("untrusted_sandbox", "the untrusted box of an agent (layers base, build, agent)", "agent-box", ""),
    "agent-box-dev": ("untrusted_sandbox", "agent-box with the dev tools (layers base, build, agent, dev)",
                      "agent-box", "dev-"),
    "agent-box-browser": ("untrusted_sandbox", "agent-box with Chromium (layers base, build, agent, browser)",
                          "agent-box", "browser-"),
    "agent-box-dind": ("untrusted_sandbox", "agent-box with Docker for the box (layers base, build, agent, dind)",
                       "agent-box", "dind-"),
    "host": ("trusted_host", "the trusted host image of podinit adopt and replace (layers base, build, host)",
             "host", ""),
    "web": ("untrusted_sandbox", "the system of a browser tab or another small engine (layers base, web)", "web", ""),
}
# The rungs of images/boot/check.sh, in the order of release.yml.
RUNGS = ("container", "kvm", "tcg", "uml")
# The EROFS algorithm numbers (fs/erofs/erofs_fs.h, Z_EROFS_COMPRESSION_*).
EROFS_ALGS = ("lz4", "lzma", "deflate", "zstd")
EROFS_MAGIC = 0xE0F5E1E2
INCOMPAT_ZERO_PADDING = 0x1
INCOMPAT_COMPR_CFGS = 0x2


class Fault(Exception):
    pass


def die(msg, code=1):
    print(f"artifact.py: {msg}", file=sys.stderr)
    sys.exit(code)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def erofs_algorithms(sb):
    """The compression algorithms of an EROFS image from its first 1152
    bytes (the superblock at 1024). With COMPR_CFGS the image lists them
    in available_compr_algs; else a compressed image is LZ4 (mkfs.erofs
    sets ZERO_PADDING then), and an image without it is not compressed."""
    if len(sb) < 1024 + 128:
        raise Fault("the file is shorter than an EROFS superblock")
    magic, = struct.unpack_from("<I", sb, 1024)
    if magic != EROFS_MAGIC:
        raise Fault(f"no EROFS magic (0x{magic:08x})")
    incompat, = struct.unpack_from("<I", sb, 1024 + 80)
    algs, = struct.unpack_from("<H", sb, 1024 + 84)
    if incompat & INCOMPAT_COMPR_CFGS:
        if algs >> len(EROFS_ALGS):
            raise Fault(f"an unknown EROFS algorithm (bitmap 0x{algs:04x})")
        return [a for i, a in enumerate(EROFS_ALGS) if algs & (1 << i)]
    return ["lz4"] if incompat & INCOMPAT_ZERO_PADDING else []


def oci_digest(path):
    """The digest of the one manifest of index.json in an OCI archive."""
    with tarfile.open(path, "r:") as t:
        for m in t:
            if m.name in ("index.json", "./index.json") and m.isfile():
                index = json.load(t.extractfile(m))
                break
        else:
            raise Fault("no index.json")
    mans = index.get("manifests") if isinstance(index, dict) else None
    if not isinstance(mans, list) or len(mans) != 1:
        raise Fault("index.json has not one manifest")
    d = mans[0].get("digest", "")
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", d):
        raise Fault(f"the manifest digest {d!r} is not sha256:HEX")
    return d


def buildinfo(path, iid):
    """What only the build knows: the digest of the OCI manifest, and the raw
    ext4 image. A COW file is valid against exactly these bytes with exactly
    this mtime (the COW header of User-Mode Linux has the mtime)."""
    with open(path, encoding="utf-8") as f:
        text = f.read()

    def one(what, pattern):
        found = re.findall(pattern, text, re.M)
        if len(found) != 1:
            raise Fault(f"{iid}: the BUILDINFO has not one {what} line")
        return found[0]

    digest = one("OCI manifest", r"^OCI manifest (\S+)$")
    epoch = one("image", rf"^image {re.escape(iid)}: .*, SOURCE_DATE_EPOCH ([0-9]{{1,10}})$")
    total, size = one("ext4", r"^ext4 \(decompressed\) sha256 ([0-9a-f]{64}), ([1-9][0-9]*) bytes; .+$")
    if int(epoch) > 0xffffffff:
        raise Fault(f"{iid}: the mtime {epoch} does not fit into a COW header")
    return digest, {"sha256": total, "size": int(size), "mtime": int(epoch), "label": "podos", "unpack": "zstd -d"}


def entry(d, name, role):
    path = os.path.join(d, name)
    return {"role": role, "asset": name, "size": os.path.getsize(path), "sha256": sha256(path)}


def manifest(d, release, image, arch, ghcr):
    """The manifest of IMAGE-ARCH, or None when DIR has no OCI archive of it."""
    iid = f"{image}-{arch}"
    if not os.path.isfile(os.path.join(d, f"{iid}.oci.tar")):
        return None
    files = []
    for suffix, role in (("oci.tar", "oci_archive"), ("erofs", "erofs"), ("ext4.zst", "ext4_zst"),
                         ("packages.txt", "packages"), ("BUILDINFO.txt", "buildinfo")):
        if not os.path.isfile(os.path.join(d, f"{iid}.{suffix}")):
            raise Fault(f"{iid}: no {iid}.{suffix}")
        files.append(entry(d, f"{iid}.{suffix}", role))
    for suffix, role in (("kwroot.erofs", "erofs_kwroot"), ("kwroot.json", "kwroot_descriptor")):
        if os.path.isfile(os.path.join(d, f"{iid}.{suffix}")):
            files.append(entry(d, f"{iid}.{suffix}", role))
    rungs = [r for r in RUNGS if os.path.isfile(os.path.join(d, f"{iid}-{r}.json"))]
    for r in rungs:
        files.append(entry(d, f"{iid}-{r}.json", "rung"))
    mounts = sorted((n for n in os.listdir(d) if re.fullmatch(re.escape(iid) + r"-erofs-[a-z0-9-]+\.txt", n)),
                    key=lambda n: n[:-4])
    for n in mounts:
        files.append(entry(d, n, "rung"))
    digest = oci_digest(os.path.join(d, f"{iid}.oci.tar"))
    told, ext4 = buildinfo(os.path.join(d, f"{iid}.BUILDINFO.txt"), iid)
    if told != digest:
        raise Fault(f"{iid}: the OCI archive has the manifest {digest}, the BUILDINFO names {told}")
    with open(os.path.join(d, f"{iid}.erofs"), "rb") as f:
        try:
            algs = erofs_algorithms(f.read(1024 + 128))
        except Fault as e:
            raise Fault(f"{iid}.erofs: {e}") from None
    trust, desc, name, prefix = IMAGES[image]
    oci = {"manifest_digest": digest}
    if ghcr:
        oci["reference"] = f"{ghcr}/{name}:{prefix}debian13-{arch}"
    return {
        "schema": "podos-artifact-2",
        "kind": "image",
        "target": image,
        "description": desc,
        "release": release,
        "arch": arch,
        "linking": "none",
        "trust": trust,
        "oci": oci,
        "ext4": ext4,
        "erofs_algorithms": algs,
        "rungs": rungs + [n[len(iid) + 1:-4] for n in mounts],
        "files": files,
    }


def write(path, doc):
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=1, sort_keys=True)
        f.write("\n")
    os.replace(path + ".tmp", path)


def run(d, release, ghcr):
    n = 0
    for image in IMAGES:
        for arch in ARCHS:
            doc = manifest(d, release, image, arch, ghcr)
            if doc is None:
                continue
            write(os.path.join(d, f"{image}-{arch}-artifact.json"), doc)
            n += 1
    if n == 0:
        raise Fault(f"no image in {d}")
    return n


def main(argv):
    args = argv[1:]
    ghcr = ""
    if len(args) == 4 and args[2] == "--ghcr":
        ghcr = args[3]
        args = args[:2]
    if len(args) != 2 or (ghcr and not re.fullmatch(r"[a-z0-9.-]+(/[a-z0-9._-]+)+", ghcr)):
        die("usage: artifact.py DIR RELEASE [--ghcr REPO]", 64)
    d, release = args
    if not os.path.isdir(d):
        die(f"no directory {d}")
    try:
        n = run(d, release, ghcr)
    except (Fault, OSError, ValueError, tarfile.TarError) as e:
        die(str(e))
    print(f"image manifests: {n} in {d}")


if __name__ == "__main__":
    main(sys.argv)
