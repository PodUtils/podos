#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The COW check of the UML targets (T-087, GitHub #45). A guest writes files
# to an ext4 behind a COW file (ubd0=COW,BACKING) and powers off. Then:
# cowcheck.py finds no written block whose bit is clear in the bitmap on
# disk, e2fsck finds no fault in the merged disk, and the next boot of the
# same COW file finds each file as it was left, rewrites half of them, and a
# third boot compares again. The first boot has a send buffer of the I/O pipe
# of one byte, so that the requeue path of the driver runs (patch 0046).
#
#   kernels/linux/boot/cow.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel (ncpus=4
# seccomp=on). COW_REQUEUE=any accepts a kernel with no requeue counter.
# Exit codes: 0 pass or skip, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/cow"
d="$(realpath "$3/cow")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)"
PATH="$PATH:/usr/sbin:/sbin"
fail() { echo "boot check $name: fail: COW: $*" >&2; exit 1; }
if ! command -v mkfs.ext4 >/dev/null || ! command -v e2fsck >/dev/null; then
	echo "boot check $name: COW: skipped: no mkfs.ext4 or e2fsck on the host"
	exit 0
fi
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/root/init" "$here/cow-init.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
truncate -s 128M "$d/base.img"
# 4 KiB blocks: cowcheck.py looks at whole blocks of this size.
mkfs.ext4 -q -F -b 4096 -O metadata_csum -E lazy_itable_init=0,lazy_journal_init=0 "$d/base.img"
base="$(sha256sum "$d/base.img")"
t0=$SECONDS again=""
for round in 1 2 3; do
	small=() rc=0
	[ "$round" != 1 ] || small=(ubd.pipe_sndbuf=1)
	env TMPDIR="$d/tmp" timeout -k 10 180 "$image" mem=256M "$@" "${small[@]}" "ubd0=$d/cow.img,$d/base.img" "podoscow=$round" \
		initrd="$d/init.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid="cow$round" panic=-1 </dev/null >"$d/console$round.log" 2>&1 || rc=$?
	if ! grep -aq 'PODOS-COW-OK' "$d/console$round.log" || [ "$rc" != 0 ]; then
		grep -a 'podos-cow' "$d/console$round.log" | sed -n 1,10p >&2 || true
		tail -n 12 "$d/console$round.log" | cut -c1-200 >&2
		fail "boot $round: exit $rc"
	fi
	if [ "$round" = 1 ]; then
		again="$(sed -n 's/^podos-cow: requeues \([0-9]*\).*/\1/p' "$d/console1.log")"
		[ "${again:-0}" -gt 0 ] || [ "${COW_REQUEUE:-}" = any ] || fail "no request was sent again (${again:-no counter}): the check did not reach the requeue path"
	fi
	cp --sparse=always "$d/base.img" "$d/merged.img"
	python3 -I "$here/cowcheck.py" "$d/cow.img" "$d/merged.img" >"$d/cowcheck.txt" || fail "after boot $round: $(tail -n 1 "$d/cowcheck.txt") (cowcheck.py: blocks with data and a clear bit)"
	e2fsck -fn "$d/merged.img" >"$d/e2fsck.txt" 2>&1 || { tail -n 20 "$d/e2fsck.txt" >&2; fail "after boot $round: e2fsck finds faults in the merged disk"; }
done
[ "$(sha256sum "$d/base.img")" = "$base" ] || fail "the backing file changed"
echo "boot check $name: COW: three boots of one COW file, $(tail -n 1 "$d/cowcheck.txt"), ${again:-no} requeues, e2fsck clean after each ($((SECONDS - t0)) s)${*:+: $*}"
rm -rf "${d:?}"
