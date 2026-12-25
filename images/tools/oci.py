#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write an OCI image layout from layer tars, deterministically.

    oci.py OUTDIR ARCH EPOCH REF LAYER.tar...

Each layer is compressed with gzip (level 9, no name, mtime 0). The
config and the manifest are canonical JSON (sorted keys, no spaces).
OUTDIR gets oci-layout, index.json (with REF as the ref name) and
blobs/sha256/. manifest.json names the same blobs for `docker load`, whose own
store takes no OCI layout; other programs ignore it. It prints the digest of
the manifest.

Exit codes: 0 done, 1 a layer cannot be read, 64 usage.
"""
import gzip
import hashlib
import io
import json
import os
import sys
import time

MT_MANIFEST = "application/vnd.oci.image.manifest.v1+json"
MT_CONFIG = "application/vnd.oci.image.config.v1+json"
MT_LAYER = "application/vnd.oci.image.layer.v1.tar+gzip"


def canon(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":")).encode()


def put(out, data):
    d = hashlib.sha256(data).hexdigest()
    path = os.path.join(out, "blobs", "sha256", d)
    with open(path, "wb") as f:
        f.write(data)
    return {"digest": "sha256:" + d, "size": len(data)}


def blob_path(desc):
    return "blobs/" + desc["digest"].replace(":", "/")


def main(argv):
    if len(argv) < 6:
        print("usage: oci.py OUTDIR ARCH EPOCH REF LAYER.tar...", file=sys.stderr)
        return 64
    out, arch, epoch, ref, layers = argv[1], argv[2], int(argv[3]), argv[4], argv[5:]
    os.makedirs(os.path.join(out, "blobs", "sha256"), exist_ok=True)
    created = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(epoch))
    diff_ids, descs, history = [], [], []
    for path in layers:
        try:
            with open(path, "rb") as f:
                raw = f.read()
        except OSError as e:
            print(f"oci: {e}", file=sys.stderr)
            return 1
        diff_ids.append("sha256:" + hashlib.sha256(raw).hexdigest())
        buf = io.BytesIO()
        with gzip.GzipFile(filename="", mode="wb", compresslevel=9, fileobj=buf, mtime=0) as z:
            z.write(raw)
        d = put(out, buf.getvalue())
        d["mediaType"] = MT_LAYER
        descs.append(d)
        history.append({"created": created, "created_by": "podos layer " + os.path.basename(path)})
    config = {
        "architecture": arch,
        "os": "linux",
        "created": created,
        "config": {
            "Env": ["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"],
            "Cmd": ["/bin/bash"],
        },
        "rootfs": {"type": "layers", "diff_ids": diff_ids},
        "history": history,
    }
    cdesc = put(out, canon(config))
    cdesc["mediaType"] = MT_CONFIG
    manifest = {
        "schemaVersion": 2,
        "mediaType": MT_MANIFEST,
        "config": cdesc,
        "layers": descs,
        "annotations": {
            "org.opencontainers.image.created": created,
            "org.opencontainers.image.source": "https://github.com/PodUtils/podos",
            "org.opencontainers.image.licenses": "0BSD AND (package licences of Debian)",
        },
    }
    mdesc = put(out, canon(manifest))
    mdesc["mediaType"] = MT_MANIFEST
    mdesc["platform"] = {"architecture": arch, "os": "linux"}
    mdesc["annotations"] = {"org.opencontainers.image.ref.name": ref}
    with open(os.path.join(out, "index.json"), "wb") as f:
        f.write(canon({"schemaVersion": 2, "mediaType": "application/vnd.oci.image.index.v1+json",
                       "manifests": [mdesc]}))
    with open(os.path.join(out, "manifest.json"), "wb") as f:
        f.write(canon([{"Config": blob_path(cdesc), "RepoTags": [ref], "Layers": [blob_path(d) for d in descs]}]))
    with open(os.path.join(out, "oci-layout"), "wb") as f:
        f.write(canon({"imageLayoutVersion": "1.0.0"}))
    print(mdesc["digest"])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
