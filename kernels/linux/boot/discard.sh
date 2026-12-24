#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The discard check of the UML targets. A guest deletes small files and a
# large one on an ext4 with the mount option "discard" (discard-init.c).
# - The disk gets each freed block about one time (patch 0080).
# - A remount with "nodiscard" ends the queue (patch 0081).
# - The file of the disk on the host gives the space back.
# - The host gets one fallocate() for each discard (patch 0082). This needs
#   strace on the host, and a kernel that does not use ptrace itself.
#
#   kernels/linux/boot/discard.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel.
# DISCARD_CALLS=require makes a missing strace a failure, DISCARD_CALLS=off
# skips that part (the ptrace mode).
# Exit codes: 0 pass or skip, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/discard"
d="$(realpath "$3/discard")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)"
PATH="$PATH:/usr/sbin:/sbin"
fail() { echo "boot check $name: fail: discard: $*" >&2; exit 1; }
if ! command -v mkfs.ext4 >/dev/null || ! command -v e2fsck >/dev/null; then
	echo "boot check $name: discard: skipped: no mkfs.ext4 or e2fsck on the host"
	exit 0
fi
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/root/init" "$here/discard-init.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
mib() { echo $(($(stat -c '%b * %B' "$1") >> 20)); }

run=()
boot() { # boot LABEL WORDS...: a new disk, then one guest
	local log="$d/$1.log" rc=0
	rm -f "$d/disk" && truncate -s 4G "$d/disk"
	mkfs.ext4 -q -F -E lazy_itable_init=0,lazy_journal_init=0 "$d/disk"
	before="$(mib "$d/disk")"
	env TMPDIR="$d/tmp" timeout -k 10 240 "${run[@]}" "$image" mem=512M "ubd0=$d/disk" "${@:2}" \
		initrd="$d/init.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid="discard-$1" panic=-1 </dev/null >"$log" 2>&1 || rc=$?
	grep -a '^discard: ' "$log" | tr -d '\r' | sed "s/^discard: /boot check $name: discard: /" || true
	if ! grep -aq 'PODOS-BOOT-OK' "$log" || [ "$rc" != 0 ]; then
		grep -a '^discard: ' "$log" >/dev/null || tail -n 12 "$log" | cut -c1-200 >&2
		fail "$1: exit $rc"
	fi
	e2fsck -fn "$d/disk" >"$d/e2fsck.txt" 2>&1 || { tail -n 20 "$d/e2fsck.txt" >&2; fail "$1: e2fsck finds faults in the disk"; }
	after="$(mib "$d/disk")"
}

t0=$SECONDS
boot space storm=2000 big=600 "$@"
[ "$after" -le $((before + 32)) ] || fail "the file of the disk had $before MiB on the host, and has $after MiB after 664 MiB were written and deleted"
space="the file of the disk: $before MiB before, $after MiB after 664 MiB were written and deleted"
boot remount remount=4000 "$@"

calls="fallocate() calls: skipped (no strace on the host, or DISCARD_CALLS=off)"
if [ "${DISCARD_CALLS:-}" != off ] && command -v strace >/dev/null; then
	run=(strace -f -qq -e "trace=openat,open,fallocate" -e signal=none -o "$d/trace")
	boot calls storm=100 big=200 "$@"
	run=()
	n="$(sed -n 's/^.*discard: .* in \([0-9]*\) discards.*$/\1/p' "$d/calls.log" | awk '{ n += $1 } END { print n + 0 }')"
	c="$(awk -v disk="\"$d/disk\"" '
		# strace cuts a call in two when another thread makes one meanwhile.
		/open/ && index($0, disk) && /<unfinished \.\.\.>$/ { cut[$1] = 1; next }
		/open[a-z]* resumed>/ && ($1 in cut) { delete cut[$1]; if (match($0, /= [0-9]+$/)) fd[substr($0, RSTART + 2)] = 1; next }
		/open/ && index($0, disk) && match($0, /= [0-9]+$/) { fd[substr($0, RSTART + 2)] = 1; next }
		/PUNCH_HOLE/ && match($0, /fallocate\([0-9]+/) { if (substr($0, RSTART + 10, RLENGTH - 10) in fd) n++ }
		END { print n + 0 }' "$d/trace")"
	# The guest counts from the first deletion on: a few more are possible.
	{ [ "$c" -ge "$((n / 2))" ] && [ "$c" -le $((n + n / 10 + 8)) ]; } || fail "$n discards of the guest are $c fallocate() calls on the host"
	calls="$n discards are $c fallocate() calls on the host"
elif [ "${DISCARD_CALLS:-}" = require ]; then
	fail "DISCARD_CALLS=require, but the host has no strace"
fi
echo "boot check $name: discard: $space; $calls ($((SECONDS - t0)) s)${*:+: $*}"
rm -rf "${d:?}"
