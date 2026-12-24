#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# A flush of a UML disk and the page cache of the host (T-202, patch 0122).
#
#   ubdsync.sh TARGET IMAGE WORKDIR ZIG [WORD...]
#
# Boots of ubdsync-init.c, on a disk with no COW file (each part) and with one
# (lat, kill, mix):
#   lat    strace makes each fdatasync() of the host take 2 s: a read and a write
#          of another process must not wait for it
#   hold   640 MiB with no flush, and each write-out of the host takes 0.3 s more: the
#          host must bring the data to its disk on the way, not at the flush, and
#          an error of such a write-out must come back with the next flush of
#          the guest, one time
#   sync   the same slow host, and a guest process that appends to a file: a sync()
#          beside it waits for what was written before it, not for the process to
#          end (patch 0123)
#   kill   SIGKILL to the kernel: the last number that a flush confirmed is there
#   mix    a read beside the first write of a block sees no hole of the COW file
# lat and hold need strace, and do not go with ptrace mode: UBDSYNC_CALLS=off
# leaves them out, and require makes a host with no strace a fault. WORD: more
# words of the UML command line. Exit codes: 0 pass or skipped, 1 fail.
set -euo pipefail
name="$1" image="$2" d="$3/ubdsync" zig="$4" here="$(cd "$(dirname "$0")" && pwd)"
shift 4
fail() { echo "boot check $name: fail: ubdsync: $*" >&2; [ ! -f "$d/log" ] || tail -n 8 "$d/log" | cut -c1-200 >&2; exit 1; }
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
trap 'rm -f "/dev/shm/podos-ubdsync.$$"' EXIT
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/root/init" "$here/ubdsync-init.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) >"$d/init.cpio"
extra=("$@") run=()
new() { rm -f "$d/disk" "$d/cow" && head -c 268435456 /dev/zero | tr '\0' '\377' >"$d/disk"; }
# boot PART DISK: one guest; its lines go to $d/log.
boot() {
	env TMPDIR="$d/tmp" timeout -k 5 120 "${run[@]}" "$image" mem=256M "ubd0=$2" "flushpart=$1" "${extra[@]}" initrd="$d/init.cpio" \
		con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid="ubdsync" panic=-1 </dev/null >"$d/log" 2>&1 || true
}
line() { grep -a "^ubdsync: $1" "$d/log" | tail -n 1 | tr -d '\r'; }
ended() { grep -aq '^ubdsync: END' "$d/log" || fail "$1: the guest did not end its part"; }

calls=""
if [ "${UBDSYNC_CALLS:-}" != off ] && command -v strace >/dev/null && command -v mkfs.ext4 >/dev/null; then
	trace=(strace -f -qq -e "trace=fdatasync,sync_file_range" -e signal=none -o "$d/trace")
	for disk in "$d/disk" "$d/cow,$d/disk"; do
		new
		run=("${trace[@]}" -e inject=fdatasync:delay_enter=2000000)
		boot lat "$disk"; run=(); ended "lat"
		read -r f r w <<<"$(line flush | sed -E 's/[^0-9]+/ /g')"
		[ "$f" -ge 1900 ] || fail "lat: the flush took $f ms: strace did not delay it"
		{ [ "$r" -lt 1000 ] && [ "$w" -lt 1000 ]; } || fail "lat: beside a flush of $f ms a read took $r ms and a write $w ms"
		calls="$calls beside a flush of $f ms the longest read took $r ms, the longest write $w ms;"
	done
	# The host call of a hold depends on the file system: this one, and a tmpfs.
	for at in "$d" /dev/shm; do
		disk="$at/podos-ubdsync.$$"
		{ [ "$at" = "$d" ] || { [ "$(stat -f -c %T "$at" 2>/dev/null)" = tmpfs ] &&
			[ "$(df -B1M --output=avail "$at" | tail -n 1)" -ge 1024 ]; }; } || continue
		new && mv "$d/disk" "$disk"
		run=("${trace[@]}" -e inject=fdatasync,sync_file_range:delay_enter=300000)
		boot hold "$disk"; run=(); ended "hold on $(stat -f -c %T "$at")"
		n="$(grep -cE '(fdatasync|sync_file_range)\(' "$d/trace" || true)"
		[ "$n" -ge 4 ] || fail "hold: $n calls of the host for 640 MiB of writes and two flushes"
		[ "$(line 'hold: flush:')" = "ubdsync: hold: flush: ok" ] || fail "hold: $(line 'hold: flush:')"
		# The first call comes before the first flush.
		run=("${trace[@]}" -e inject=fdatasync,sync_file_range:error=EIO:when=1)
		boot hold "$disk"; run=(); ended "hold with an error"
		[ "$(line 'hold: flush:')" != "ubdsync: hold: flush: ok" ] || fail "hold: the host reported EIO for a write, and the flush of the guest says ok"
		[ "$(line 'hold: flush again:')" = "ubdsync: hold: flush again: ok" ] || fail "hold: the error came two times"
		rm -f "$disk"
		calls="$calls $n calls of the host for 640 MiB ($(stat -f -c %T "$at")), an error of one comes with the next flush;"
	done
	rm -f "$d/disk" && truncate -s 4G "$d/disk" && mkfs.ext4 -q -F "$d/disk"
	run=("${trace[@]}" -e inject=fdatasync,sync_file_range:delay_enter=1000000)
	boot sync "$d/disk"; run=(); ended "sync"
	n="$(line sync | tr -dc '0-9')"
	{ [ "$n" -lt 10000 ] && line sync | grep -aq 'still appends'; } || fail "$(line sync)"
	calls="$calls a sync beside a process that appends took $n ms;"
elif [ "${UBDSYNC_CALLS:-}" = require ]; then
	fail "UBDSYNC_CALLS=require, but the host has no strace or no mkfs.ext4"
else
	calls=" the calls of the host: skipped (no strace, or UBDSYNC_CALLS=off);"
fi

for disk in "$d/disk" "$d/cow,$d/disk"; do
	new
	env TMPDIR="$d/tmp" "$image" mem=256M "ubd0=$disk" flushpart=kill "${extra[@]}" initrd="$d/init.cpio" con0=fd:0,fd:1 con=null \
		uml_dir="$d/uml" umid=ubdsync panic=-1 </dev/null >"$d/log" 2>&1 &
	p=$!
	for _ in $(seq 600); do [ "$(grep -ac '^ubdsync: synced' "$d/log" || true)" -ge 300 ] && break; sleep 0.1; done
	kill -KILL "$p"; wait "$p" 2>/dev/null || true
	want="$(grep -a '^ubdsync: synced [0-9]*.$\|^ubdsync: synced [0-9]*$' "$d/log" | tail -n 1 | tr -dc '0-9')"
	[ "${want:-0}" -ge 300 ] || fail "kill: only ${want:-0} flushes in 60 s"
	boot check "$disk"; ended "check"
	have="$(line check: | tr -dc '0-9')"
	[ "$have" -ge "$want" ] || fail "kill: a flush confirmed $want, and the disk has $have"
done
new
boot mix "$d/cow,$d/disk"; ended "mix"
grep -aq '^ubdsync: mix: .* 0 bad' "$d/log" || fail "$(line mix:)"
echo "boot check $name: ubdsync:$calls after SIGKILL the last flush is on the disk, with and without a COW file; $(line mix: | sed 's/^ubdsync: //')${extra[*]:+: ${extra[*]}}"
rm -rf "${d:?}"
