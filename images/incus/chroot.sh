#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Run closure.sh in a Debian chroot of the snapshot of images/pin.env. A
# host such as Ubuntu 24.04 has an sqv with no --cleartext, which
# closure.sh needs; the chroot gives it the tools of Debian 13. release.yml
# uses this script on its runners.
#
#   images/incus/chroot.sh BASE.ext4 IMAGE ARCH OUTDIR
#
# The arguments are those of closure.sh. The chroot (mmdebstrap, the
# variant apt and the tools of closure.sh) stays in PODOS_WORK/tools
# (default .work/incus/tools) and is made once. Needs root, mmdebstrap and
# debian-archive-keyring.
# Exit codes: those of closure.sh, and 1 when the chroot cannot be made,
# 64 usage.
set -euo pipefail

[ $# -eq 4 ] || { echo "usage: $0 BASE.ext4 IMAGE ARCH OUTDIR" >&2; exit 64; }
base="$1" image="$2" arch="$3" out="$4"
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
. "$here/../pin.env"
die() { echo "chroot.sh: $1" >&2; exit "${2:-1}"; }
[ -f "$base" ] || die "no base image $base" 64
[ "$(id -u)" = 0 ] || die "run as root (mmdebstrap, mount and chroot)"
command -v mmdebstrap >/dev/null || die "the tool mmdebstrap is not installed"
work="${PODOS_WORK:-$repo/.work/incus}"
root="$work/tools"
. "$here/../tools/mirror.sh"
mirror_start
snap="$PODOS_MIRROR/archive"
mkdir -p "$out" "$work"
base="$(cd "$(dirname "$base")" && pwd)/$(basename "$base")"
out="$(cd "$out" && pwd)"

# 1. The chroot: the tools of closure.sh from the pinned snapshot. The
# stamp holds the snapshot, so a new pin makes a new chroot.
stamp="$root/.podos-incus-tools"
# A mount that remains from a killed run must not be removed with the
# chroot (/dev and OUTDIR are read-write binds).
if awk -v r="$root" '$2 == r || index($2, r "/") == 1 { f = 1 } END { exit !f }' /proc/self/mounts; then
	die "a mount under $root remains: unmount it first"
fi
if [ "$(cat "$stamp" 2>/dev/null)" != "$DEBIAN_SNAPSHOT" ]; then
	rm -rf --one-file-system "$root"
	echo "=== chroot.sh: mmdebstrap $DEBIAN_SUITE at $DEBIAN_SNAPSHOT into $root" >&2
	mmdebstrap --mode=root --variant=apt \
		--include=bash,ca-certificates,curl,sqv,e2fsprogs,xz-utils,erofs-utils \
		--keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
		--aptopt='Acquire::Check-Valid-Until "false"' \
		"$DEBIAN_SUITE" "$root" \
		"deb [check-valid-until=no] $snap/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE main" \
		"deb [check-valid-until=no] $snap/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-updates main" \
		"deb [check-valid-until=no] $snap/debian-security/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-security main" \
		>"$work/tools.log" 2>&1 || { tail -n 30 "$work/tools.log" >&2; rm -rf --one-file-system "$root"; die "mmdebstrap failed"; }
	echo "$DEBIAN_SNAPSHOT" >"$stamp"
fi

# 2. The mounts: the repository read-only, the directory of the base
# read-only, OUTDIR read-write. They go away on exit.
mounts=()
cleanup() {
	local i
	for ((i = ${#mounts[@]} - 1; i >= 0; i--)); do umount -l "${mounts[$i]}" 2>/dev/null || true; done
}
trap cleanup EXIT
bind() {
	mkdir -p "$root$2"
	mount --bind "$1" "$root$2" || die "cannot bind $1 to $root$2"
	mounts+=("$root$2")
	[ "${3:-}" != ro ] || mount -o remount,bind,ro "$root$2" || die "cannot make $root$2 read-only"
}
bind /dev /dev
mkdir -p "$root/proc" && mount -t proc proc "$root/proc" && mounts+=("$root/proc") || die "cannot mount proc"
bind "$repo" /podos ro
bind "$(dirname "$base")" /base ro
bind "$out" /out
cp -L /etc/resolv.conf "$root/etc/resolv.conf"

# 3. closure.sh in the chroot, with its own work directory.
rc=0
chroot "$root" /usr/bin/env -i PODOS_MIRROR="$PODOS_MIRROR" PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LC_ALL=C.UTF-8 \
	PODOS_WORK=/work ${INCUS_ROOTS:+INCUS_ROOTS="$INCUS_ROOTS"} \
	/bin/bash /podos/images/incus/closure.sh "/base/$(basename "$base")" "$image" "$arch" /out || rc=$?
exit "$rc"
