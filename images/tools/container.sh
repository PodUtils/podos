#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Run a command in the build container of the images, as root of a namespace
# that runs the programs of an architecture (arch-ns.py). So a host with
# docker builds each image for both architectures, with no package and no
# change of the host:
#
#   images/tools/container.sh arm64 images/build.sh agent-box arm64
#
# The repository is at the same path in the container (read-only), and the
# work directory PODOS_WORK too (writable). At the end the files of the
# command get the owner of the caller. Needs docker (or podman through
# DOCKER=podman, as root) and Linux 6.7 or later.
# Exit codes: the exit code of the command, 69 when the host cannot do this.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${PODOS_WORK:-$repo/.work/images}"
docker="${DOCKER:-docker}"
. "$repo/images/pin.env"
mkdir -p "$work"
tag="podos-image-build:$(cat "$here/Dockerfile" "$repo/images/pin.env" | sha256sum | cut -c1-12)"
"$docker" image inspect "$tag" >/dev/null 2>&1 ||
	"$docker" build -q -t "$tag" --build-arg "SNAPSHOT=$DEBIAN_SNAPSHOT" - <"$here/Dockerfile" >&2
# Only a foreign architecture needs the namespace. Without it the command has
# all rights of the container, and all ids.
ns=(python3 -I "$here/arch-ns.py" "$1")
case "$(uname -m):$1" in x86_64:amd64 | aarch64:arm64) ns=() ;; esac
shift
exec "$docker" run --rm --privileged --network host --name "podos-image-build-$$" \
	-e PODOS_WORK="$work" -e PODOS_DL="$work/dl" -e OWNER="$(id -u):$(id -g)" \
	-e PODOS_KEPT_ONLY -e PODOS_MIRROR_HOSTS -e PODOS_MIRROR_RECORD -e PODOS_MIRROR_KEPT \
	-e PODOS_SMOKE_LIMITED \
	-v "$repo:$repo:ro" -v "$work:$work" -w "$repo" "$tag" \
	sh -c 'rc=0; "$@" || rc=$?; chown -R "$OWNER" "$PODOS_WORK/out" "$PODOS_WORK/dl" 2>/dev/null; chown "$OWNER" "$PODOS_WORK" "$PODOS_WORK"/* 2>/dev/null; exit $rc' \
	sh "${ns[@]}" "$@"
