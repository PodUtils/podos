#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Check an OCI image layout: what a registry or an engine checks first.

    ocicheck.py DIR

oci-layout is version 1.0.0; each descriptor of index.json, of each
manifest and of its config names a blob of that digest and size; each
diff_id of the config is the SHA-256 of the decompressed layer at its
place. manifest.json (for `docker load`) names the blobs of the one manifest.
Prints one line per fault.

Exit codes: 0 the layout holds, 1 a fault, 64 usage.
"""
import gzip
import hashlib
import json
import os
import sys


def main(argv):
    if len(argv) != 2:
        print("usage: ocicheck.py DIR", file=sys.stderr)
        return 64
    d = argv[1]
    faults = []

    def blob(desc):
        alg, _, hexd = desc["digest"].partition(":")
        path = os.path.join(d, "blobs", alg, hexd)
        try:
            with open(path, "rb") as f:
                data = f.read()
        except OSError:
            faults.append(f"no blob {desc['digest']}")
            return b""
        if hashlib.sha256(data).hexdigest() != hexd:
            faults.append(f"blob {desc['digest']} has another digest")
        if len(data) != desc["size"]:
            faults.append(f"blob {desc['digest']} has size {len(data)}, not {desc['size']}")
        return data

    try:
        layout = json.load(open(os.path.join(d, "oci-layout")))
        index = json.load(open(os.path.join(d, "index.json")))
        docker = json.load(open(os.path.join(d, "manifest.json")))
    except (OSError, ValueError) as e:
        print(f"ocicheck: {e}")
        return 1
    if layout.get("imageLayoutVersion") != "1.0.0":
        faults.append("oci-layout is not version 1.0.0")
    want = []
    for m in index.get("manifests", []):
        manifest = json.loads(blob(m) or b"{}")
        config = json.loads(blob(manifest.get("config", {"digest": ":", "size": 0})) or b"{}")
        diff_ids = config.get("rootfs", {}).get("diff_ids", [])
        layers = manifest.get("layers", [])
        want.append([x.get("digest", "").replace(":", "/") for x in [manifest.get("config", {}), *layers]])
        if len(diff_ids) != len(layers):
            faults.append(f"{len(layers)} layers, {len(diff_ids)} diff_ids")
        for layer, diff_id in zip(layers, diff_ids):
            raw = gzip.decompress(blob(layer))
            if "sha256:" + hashlib.sha256(raw).hexdigest() != diff_id:
                faults.append(f"layer {layer['digest']} does not match diff_id {diff_id}")
    if [[x.removeprefix("blobs/") for x in [m.get("Config", ""), *m.get("Layers", [])]] for m in docker] != want:
        faults.append("manifest.json does not name the blobs of index.json")
    for f in faults:
        print(f"ocicheck: {d}: {f}")
    if not faults:
        print(f"ocicheck: {d}: the layout holds ({len(index.get('manifests', []))} manifest)")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
