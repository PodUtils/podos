#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Run the tests of LKL (tools/lkl/tests) as static musl programs on a
# liblkl.a: boot, disk (ext4, btrfs, xfs, vfat) and net (loopback, pipe).
#
#   kernels/lkl/check.sh LLVM SYSROOT TOOLS_LKL INCLUDE LIB WORK
#
# LLVM is the directory of the pinned LLVM, SYSROOT the musl sysroot of
# build.sh, TOOLS_LKL the directory tools/lkl of the source, INCLUDE the
# headers of LIB, LIB the liblkl.a, WORK a directory for the programs, the
# disks and the logs. WORK/check.txt gets one line for each suite.
# The programs run as this user, with no root and no network of the host.
# Needs mkfs.ext4, mkfs.btrfs, mkfs.xfs and mkfs.vfat.
# Exit codes: 0 each test passed, 1 a test failed or a tool is missing, 64 usage.
set -euo pipefail
[ $# -eq 6 ] || { echo "usage: $0 LLVM SYSROOT TOOLS_LKL INCLUDE LIB WORK" >&2; exit 64; }
llvm=$1 sr=$2 t=$3/tests inc=$4 lib=$5 work=$6
die() { echo "check.sh: $*" >&2; exit 1; }
PATH=$PATH:/usr/sbin:/sbin
for f in ext4 btrfs xfs vfat; do
	command -v mkfs.$f >/dev/null || die "no mkfs.$f on this host"
done
rm -rf "$work" && mkdir -p "$work"
cc=("$llvm/bin/clang" --target=x86_64-linux-musl "--sysroot=$sr" -resource-dir "$sr/clang"
	-static -fuse-ld=lld -rtlib=compiler-rt -unwindlib=none -O2 -w "-I$inc" "-I$t")
for p in boot disk net-test; do
	"${cc[@]}" -o "$work/$p" "$t/$p.c" "$t/test.c" "$t/cla.c" "$lib" || die "cannot build $p"
done

# The output of a test is TAP: "1..N # NAME", then "ok" or "not ok". A
# program that stops early gives fewer results than N.
# suite NAME LOG STATUS
suite() {
	local want ok bad
	want=$(sed -n '/^1\.\./{s/^1\.\.\([0-9]*\).*/\1/p;q}' "$2")
	ok=$(grep -c '^ok ' "$2" || true)
	bad=$(grep -c '^not ok ' "$2" || true)
	if [ "$3" != 0 ] || [ "$bad" != 0 ] || [ "${want:-0}" = 0 ] || [ "$ok" != "$want" ]; then
		tail -n 60 "$2" >&2
		die "$1: $ok of ${want:-0} tests passed, $bad failed, status $3"
	fi
	echo "check: $1: $ok of $want tests pass" | tee -a "$work/check.txt"
}
# run NAME PROGRAM ARG...
run() {
	local name=$1 r=0
	shift
	timeout 180 "$@" >"$work/${name// /-}.log" 2>&1 || r=$?
	suite "$name" "$work/${name// /-}.log" "$r"
}

run boot "$work/boot"
for f in ext4 btrfs xfs vfat; do
	truncate -s 320M "$work/disk.img"
	"mkfs.$f" "$work/disk.img" >"$work/mkfs.log" 2>&1 || { cat "$work/mkfs.log" >&2; die "mkfs.$f failed"; }
	run "disk $f" "$work/disk" -d "$work/disk.img" -t "$f"
	rm -f "$work/disk.img"
done
run "net loopback" "$work/net-test" --dst 127.0.0.1
# Two kernels, joined by two pipes: virtio-net and its interrupts.
mkfifo "$work/a" "$work/b"
"$work/net-test" --backend pipe --ifname "$work/a|$work/b" --ip 192.168.13.1 --netmask-len 24 \
	--sleep 170 >"$work/peer.log" 2>&1 &
peer=$!
trap 'kill $peer 2>/dev/null || true' EXIT
sleep 3
run "net pipe" "$work/net-test" --backend pipe --ifname "$work/b|$work/a" --ip 192.168.13.2 --netmask-len 24 --dst 192.168.13.1
