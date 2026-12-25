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
image=$(docker load -q -i "$1" | sed -n 's/^Loaded image: //p')
[ -n "$image" ] || { echo "dind-container.sh: docker load names no image" >&2; exit 1; }
trap 'docker image rm "$image" >/dev/null 2>&1' EXIT
docker run --rm --network none --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
	--security-opt systempaths=unconfined --device /dev/net/tun --device /dev/fuse \
	-v "$here/dindsmoke.sh:/podos-smoke.sh:ro" "$image" sh /podos-smoke.sh container
