#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The packages of the Ubuntu image as a root tar, with mmdebstrap from the
# snapshot of system.env. images/systems/build.sh runs it in the build
# container with system.env in the environment.
#
#   images/systems/ubuntu/packages.sh OUT.tar
#
# Exit codes: 0 done, 1 a step failed, 2 a checksum is wrong.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
out="$1" work="$(dirname "$1")"
. "$repo/kernels/lib.sh"
. "$repo/images/tools/mirror.sh"
mirror_start "$here/kept.env"
snap="$PODOS_MIRROR/ubuntu/$UBUNTU_SNAPSHOT"
deb=$(fetch "$UBUNTU_KEYRING_URL" "$UBUNTU_KEYRING_SHA256")
keys=$(mktemp -d)
trap 'rm -r "${keys:?}"' EXIT
dpkg-deb -x "$deb" "$keys"
include=$(grep -v -e '^#' -e '^$' "$here/packages.list" | paste -sd, -)
src=()
for s in "$UBUNTU_SUITE" "$UBUNTU_SUITE-updates" "$UBUNTU_SUITE-security"; do
	src+=("deb [check-valid-until=no] $snap $s $UBUNTU_COMPONENTS")
done
log "mmdebstrap arm64: Ubuntu $UBUNTU_SUITE at $UBUNTU_SNAPSHOT"
mmdebstrap --mode=root --variant=minbase --architectures=arm64 --include="$include" \
	--keyring="$keys/usr/share/keyrings/ubuntu-archive-keyring.gpg" \
	--aptopt='Acquire::Check-Valid-Until "false"' --aptopt='Acquire::Retries "8"' \
	--skip=output/dev --skip=cleanup/apt/lists --skip=check/qemu --customize-hook="'$repo/images/tools/mirror.sh' \"\$1\"" \
	"$UBUNTU_SUITE" "$out" "${src[@]}" >"$work/packages.log" 2>&1 ||
	{ grep -v '^[IW]:' "$work/packages.log" | tail -n 30 >&2; die "mmdebstrap failed (log: $work/packages.log)"; }
tar -xOf "$out" ./var/lib/dpkg/status |
	awk '/^Package:/ { p = $2 } /^Version:/ { print p " " $2 }' | LC_ALL=C sort >"$work/packages.txt"
