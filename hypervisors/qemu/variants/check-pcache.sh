#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The check of the variant qemu-pcache after hypervisors/qemu/check.sh
# (ported from pkgs/qemu-pcache/check.sh of PodUtils/static-pkgs).
#
#   hypervisors/qemu/variants/check-pcache.sh DIST RELEASE ARCH
#
# qemu-x86_64 runs the static qemu-img of the build, and qemu-aarch64 runs
# an arm64 qemu-img (pinned by its SHA-256), each with QEMU_PCACHE unset,
# with an empty cache, with the warm cache, and with QEMU_PCACHE_VERIFY=1
# (translate again and compare). Each run must give the same output, the
# cache must hold files after the first run with it, and the verify mode must
# find no block that differs and more than 90% in the warm cache. A run
# with a gdbstub must not use the blocks of the other runs. Then pcache-tcg.sh runs the TCG tests of upstream.
# Exit codes: 0 pass, 1 a check failed, 64 usage.
set -eu
[ "$#" -eq 3 ] || { echo "usage: check-pcache.sh DIST RELEASE ARCH" >&2; exit 64; }
dist=$1 release=$2 arch=$3
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
die() { echo "check: $*" >&2; exit 1; }
[ "$arch" = amd64 ] || die "the cache is for an x86_64 host; no check for $arch"

# The guest program of qemu-aarch64: qemu-img of qemu-11.1.3.1, linux-arm64.
GUEST_URL=https://github.com/PodUtils/static-pkgs/releases/download/qemu-11.1.3.1/qemu-img-11.1.3.1-linux-arm64.tar.gz
GUEST_SHA256=88c6ea18d9c2dca5dcd898c7339fd8968c1b470ef57663b846d26ee56983950e

for name in qemu-x86_64 qemu-aarch64 qemu-img; do
	tar -xzf "$dist/$name-$release-linux-$arch.tar.gz" -C "$work"
done
mkdir "$work/guest"
curl -qfsSL --retry 5 --max-time 300 -o "$work/guest.tar.gz" "$GUEST_URL"
echo "$GUEST_SHA256  $work/guest.tar.gz" | sha256sum -c - > /dev/null || die "$GUEST_URL has another SHA-256"
tar -xzf "$work/guest.tar.gz" -C "$work/guest"

# Run qemu-img (the program IMG) under the emulator EMU in a new directory:
# the output goes to stdout, with the paths of the directory removed.
work_of() {
	d=$(mktemp -d "$work/run.XXXXXX")
	(
		cd "$d"
		"$1" "$2" create -q -f qcow2 a.qcow2 64M
		"$1" "$2" info a.qcow2 | grep -v '^disk size:'
		"$1" "$2" convert -O raw a.qcow2 a.raw
		"$1" "$2" convert -c -O qcow2 a.raw b.qcow2
		"$1" "$2" check b.qcow2
		sha256sum a.raw
	)
	rm -rf "$d"
}

# EMU and IMG with QEMU_PCACHE unset, then with an empty cache, the warm
# cache, and the verify mode; each output must be the same.
smoke() {
	emu=$1 img=$2
	unset QEMU_PCACHE QEMU_PCACHE_VERIFY
	work_of "$emu" "$img" > "$work/stock.out" || die "$(basename "$emu") with no cache fails"
	cache=$work/cache-$(basename "$emu")
	mkdir "$cache"
	QEMU_PCACHE=$cache work_of "$emu" "$img" > "$work/cold.out" || die "$(basename "$emu") with an empty cache fails"
	n=$(find "$cache" -type f | wc -l)
	[ "$n" -gt 0 ] || die "$(basename "$emu") wrote no file into the cache"
	size=$(du -sk "$cache" | cut -f 1)
	QEMU_PCACHE=$cache work_of "$emu" "$img" > "$work/warm.out" || die "$(basename "$emu") with the warm cache fails"
	stats=$work/stats-$(basename "$emu")
	QEMU_PCACHE=$cache QEMU_PCACHE_VERIFY=1 QEMU_PCACHE_STATS=$stats work_of "$emu" "$img" > "$work/verify.out" 2> "$work/verify.err" ||
		{ cat "$work/verify.err" >&2; die "$(basename "$emu") fails in the verify mode"; }
	# hit: blocks from the cache; vok and vbad: those equal to a new
	# translation or not. A guest at another address in each process has
	# almost no hit.
	read -r hit miss vok vbad err <<EOF
$(tr ' ' '\n' < "$stats" | awk -F= '{ n[$1] += $2 } END { print n["hit"] + 0, n["miss"] + 0, n["vok"] + 0, n["vbad"] + 0, n["err"] + 0 }')
EOF
	[ "$vbad" = 0 ] && [ "$err" = 0 ] && [ "$vok" -gt 0 ] ||
		{ cat "$stats" >&2; die "$(basename "$emu"): blocks that differ or errors in the verify mode (vok=$vok vbad=$vbad err=$err)"; }
	[ "$hit" -gt $((miss * 9)) ] || die "$(basename "$emu"): the warm cache gives $hit of $((hit + miss)) blocks only"
	for m in cold warm verify; do
		cmp -s "$work/stock.out" "$work/$m.out" || { diff "$work/stock.out" "$work/$m.out" >&2 || true; die "$(basename "$emu"): the output of the $m run is not the output with no cache"; }
	done
	echo "check: $(basename "$emu") runs qemu-img with no cache, an empty cache, the warm cache and the verify mode: the same output; $hit of $((hit + miss)) blocks from the cache, each equal to a new translation; the cache holds $n files ($size KiB)"
	# With a gdbstub, qemu chains no block across a page, so that no
	# breakpoint is skipped: the blocks of other runs are not for it.
	QEMU_PCACHE=$cache "$emu" -g "$work/gdb.sock,suspend=n" "$img" --version > /dev/null ||
		die "$(basename "$emu") with a gdbstub fails"
	m=$(find "$cache" -type f | wc -l)
	[ "$m" -gt "$n" ] || die "$(basename "$emu") with a gdbstub uses the cache file of the runs with none"
	echo "check: $(basename "$emu") with a gdbstub has its own cache file"
}
smoke "$work/bin/qemu-x86_64" "$work/bin/qemu-img"
smoke "$work/bin/qemu-aarch64" "$work/guest/bin/qemu-img"
bash "$(dirname "$0")/pcache-tcg.sh" "$dist" "$release" "$arch" || die "the TCG tests of upstream fail with the cache"
echo "check: qemu-pcache $release linux-$arch: the cache passes"
