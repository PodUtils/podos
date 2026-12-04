#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Copy the hypervisor builds (hypervisors.yml artifacts) into one directory
# of release assets.
#
#   hypervisors/release-assets.sh IN OUT
#
# IN holds hypervisor-qemu-ARCH and hypervisor-qemu-VARIANT-ARCH (dist/ and
# source/ of qemu/build.sh), and
# hypervisor-NAME-ARCH, NAME cloud-hypervisor, firecracker, r64m or
# arm64emu-user (NAME/build.sh OUT). The assets keep their names; BUILDINFO.txt becomes
# NAME-ARCH-BUILDINFO.txt. A source asset comes from each
# architecture and must have the same bytes in each; one copy goes to OUT.
# Exit codes: 0 done, 1 an input is missing or two copies differ, 64 usage.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 IN OUT" >&2; exit 64; }
in=$1 out=$2
mkdir -p "$out"
die() { echo "hypervisor assets: $*" >&2; exit 1; }

# put FILE NAME: copy FILE to OUT/NAME; a second copy must be equal.
put() {
	if [ -e "$out/$2" ]; then
		cmp -s "$1" "$out/$2" || die "$2 differs between the architectures"
	else
		cp "$1" "$out/$2"
	fi
}

n=0
for d in "$in"/hypervisor-qemu-*/; do
	[ -d "$d/dist" ] || continue
	for f in "$d"/dist/* "$d"/source/*; do
		[ -f "$f" ] && put "$f" "${f##*/}"
	done
	n=$((n + 1))
done
for d in "$in"/hypervisor-cloud-hypervisor-*/ "$in"/hypervisor-firecracker-*/ \
	"$in"/hypervisor-r64m-*/ "$in"/hypervisor-arm64emu-user-*/; do
	[ -d "$d" ] || continue
	d=${d%/}
	arch=${d##*-}
	name=${d##*/hypervisor-}
	name=${name%-"$arch"}
	for f in "$d"/*; do
		b=${f##*/}
		case $b in
		SHA256SUMS) ;;
		BUILDINFO.txt) put "$f" "$name-$arch-BUILDINFO.txt" ;;
		*) put "$f" "$b" ;;
		esac
	done
	n=$((n + 1))
done
[ "$n" -gt 0 ] || die "no hypervisor build in $in"
echo "hypervisor assets: $n builds in $out"
