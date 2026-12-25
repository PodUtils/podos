#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Docker in a box that is an ordinary container: no --privileged, no systemd.
# Load agent-box-dind into the Docker of this host and run
# images/boot/dindsmoke.sh in it with the options of images/README.md.
#
#   images/boot/dind-container.sh agent-box-dind-ARCH.oci.tar
#
# The host must let a user without rights make a user namespace and mount in it
# (Ubuntu 24.04: sysctl kernel.apparmor_restrict_unprivileged_userns=0).
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail

[ $# -eq 1 ] && [ -f "$1" ] || { echo "usage: $0 agent-box-dind-ARCH.oci.tar" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
# `docker load` wants a manifest.json, which an OCI archive has not. It can name
# the blobs of the OCI layout.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
image=podos-dind-container:test
cp "$1" "$tmp/image.tar"
python3 -I - "$tmp" "$image" <<'P'
import json, sys, tarfile
d, tag = sys.argv[1:]
with tarfile.open(d + "/image.tar") as t:
    names = {n.lstrip("./"): n for n in t.getnames()}
    read = lambda n: json.load(t.extractfile(names[n]))
    blob = lambda x: "blobs/sha256/" + x["digest"].split(":")[1]
    m = read(blob(read("index.json")["manifests"][0]))
with open(d + "/manifest.json", "w") as f:
    json.dump([{"Config": blob(m["config"]), "RepoTags": [tag], "Layers": [blob(x) for x in m["layers"]]}], f)
P
tar -C "$tmp" -rf "$tmp/image.tar" manifest.json
docker load -q -i "$tmp/image.tar"
rm -f "$tmp/image.tar"
trap 'rm -rf "$tmp"; docker image rm "$image" >/dev/null 2>&1' EXIT
docker run --rm --network none --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
	--security-opt systempaths=unconfined --device /dev/net/tun --device /dev/fuse \
	-v "$here/dindsmoke.sh:/podos-smoke.sh:ro" "$image" sh /podos-smoke.sh container
