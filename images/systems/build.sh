#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build the image of a system beside the image web: Ubuntu, Arch Linux ARM or
# Alpine for the unkernel bundle (README.md).
#
#   images/systems/build.sh SYSTEM [all|packages|root|image|record BUNDLE]
#
#   packages  SYSTEM/packages.sh: the pinned packages as a root tar. It is
#             kept until an input of the step changes
#   root      SYSTEM/leaf.sh on a copy of that root: the user, the units, the
#             guest program; one tar with sorted names and fixed times
#   image     $OUT/SYSTEM-arm64.kwroot.erofs and .json (images/web/kwroot.sh)
#   record    boot the image on the kernel BUNDLE and write
#             SYSTEM/boot-files.arm64, the files that a boot reads
#
# The first two run in the build container (images/tools/container.sh), which
# needs docker and Linux 6.7 or later. Variables: PODOS_WORK (default
# .work/images), OUT (default $PODOS_WORK/out/SYSTEM-arm64).
# Exit codes: 0 done, 1 a step failed, 2 a checksum is wrong, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
system="${1:-}" step="${2:-all}"
[ -n "$system" ] && [ -f "$here/$system/system.env" ] || { sed -n '3,20s/^# \{0,1\}//p' "$0" >&2; exit 64; }
export PODOS_WORK="${PODOS_WORK:-$repo/.work/images}"
w="$PODOS_WORK/systems/$system"
out="${OUT:-$PODOS_WORK/out/$system-arm64}"
. "$repo/kernels/lib.sh"
set -a
. "$repo/images/web/settings.env"
# shellcheck source=images/systems/alpine/system.env
. "$here/$system/system.env"
PODOS_DL="${PODOS_DL:-$PODOS_WORK/dl}"
set +a
mkdir -p "$w"

contained() { "$repo/images/tools/container.sh" arm64 "$here/build.sh" "$system" "$1"; }

# What packages.tar depends on: the files of the system but its leaf.
inputs() {
	cat "$here/$system/system.env" "$here/$system/packages".* "$repo/images/tools/Dockerfile" "$repo/images/pin.env" |
		sha256sum | cut -c1-64
}

in_packages() {
	[ "$(cat "$w/packages.inputs" 2>/dev/null)" != "$(inputs)" ] || return 0
	rm -f "$w/packages.tar" "$w/packages.inputs"
	"$here/$system/packages.sh" "$w/packages.new.tar"
	mv "$w/packages.new.tar" "$w/packages.tar"
	inputs >"$w/packages.inputs"
	log "$system: the packages take $(($(stat -c %s "$w/packages.tar") >> 20)) MiB"
}

in_root() {
	local t="$w/tree" d
	# Never remove a tree with the /dev of the host in it.
	! grep -q " $t/" /proc/mounts || die "a mount is left in $t"
	[ ! -d "$t" ] || rm -r "${t:?}"
	mkdir -p "$t"
	tar -xpf "$w/packages.tar" --numeric-owner --xattrs --xattrs-include='*' -C "$t"
	mkdir -p "$t/proc" "$t/dev"
	mount -t proc proc "$t/proc"
	mount --rbind /dev "$t/dev"
	log "$system: the leaf"
	"$here/$system/leaf.sh" "$t" >"$w/leaf.log" 2>&1 || { tail -n 30 "$w/leaf.log" >&2; die "the leaf failed (log: $w/leaf.log)"; }
	umount "$t/proc"
	umount -R "$t/dev" 2>/dev/null || umount -l "$t/dev"
	for d in dev proc sys run tmp; do [ -z "$(ls -A "$t/$d" 2>/dev/null)" ] || die "the image has files in /$d"; done
	# Nothing of the build host: its name, its search domains, its paths.
	d=$(sed -n 's/^search //p' /etc/resolv.conf | tr ' ' '\n' | grep -v '^\.*$' || true)
	d=$(printf '%s\n' "$(uname -n)" "$PODOS_WORK" "$repo" $d | grep -rlF -f - "$t/etc" "$t/var" "$t/root" "$t/home" 2>/dev/null || true)
	[ -z "$d" ] || die "a file names the build host: $d"
	tar --sort=name --format=posix --mtime="@$SOURCE_DATE_EPOCH" --clamp-mtime --numeric-owner --xattrs --xattrs-include='*' \
		--pax-option='exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime' -C "$t" -cf "$w/root.new.tar" .
	mv "$w/root.new.tar" "$w/root.tar"
	rm -r "${t:?}"
	log "$system: $(sha256sum <"$w/root.tar" | cut -c1-16) root.tar, $(($(stat -c %s "$w/root.tar") >> 20)) MiB"
}

kwroot() {
	KWROOT_NAME="$system" KWROOT_DIR="$here/$system" KWROOT_VERSION="$SYSTEM_VERSION" KWROOT_CHECKS="$SYSTEM_CHECKS" KWROOT_FOLDERS="${SYSTEM_FOLDERS-$WEB_FOLDERS}" \
		"$repo/images/web/kwroot.sh" "$@"
}

in_image() {
	mkdir -p "$out"
	kwroot build "$w/root.tar" "$out/$system-arm64.kwroot"
	cp "$w/packages.txt" "$out/$system-arm64.packages.txt"
	(cd "$out" && sha256sum "$system-arm64".* >SHA256SUMS && cat SHA256SUMS)
}

case "$step" in
all) contained in-packages; contained in-root; in_image ;;
packages) contained in-packages ;;
root) contained in-root ;;
image) in_image ;;
record) kwroot record "$w/root.tar" "${3:?record needs the kernel bundle}" ;;
in-packages) in_packages ;;
in-root) in_root ;;
*) die "unknown step $step" 64 ;;
esac
