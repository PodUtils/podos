#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# A flush of a UML disk and the page cache of the host (T-202, patch 0122).
#
#   ubdsync.sh TARGET IMAGE WORKDIR ZIG [WORD...]
#
# Boots of ubdsync-init.c, on a disk with no COW file (each part) and with one
# (lat, kill, mix):
#   lat    each fdatasync() of the host takes 2 s: a read and a write of another
#          process must not wait for it
#   hold   640 MiB with no flush, and each write-out of the host takes 0.3 s more: the
#          host must bring the data to its disk on the way, not at the flush, and
#          an error of such a write-out must come back with the next flush of
#          the guest, one time
#   flood  96 direct writers and a write-out of 1.5 s: a read must not wait for it
#   order  a flush starts only when the write before it is in the file, and the next
#          write only after the flush
#   lost   a write that fails on the host fails in the guest, and no other one
#   two    two busy disks share what the host takes
#   kill   SIGKILL to the kernel: the last number that a flush confirmed is there
#   again  a restart in place while programs write: what was flushed is there
#   full   reads that come after a write fill the way to the write thread: the
#          next write must start again when there is room (blk-mq starts only
#          the queue whose request has ended)
#   mix    a read beside the first write of a block sees no hole of the COW file
# All but kill, again, full and mix need slowcall.c, which delays calls of the host or lets them
# fail. A host that cannot do that skips them; UBDSYNC_CALLS=require makes that a
# fault, and UBDSYNC_CALLS=off leaves them out. WORD: more words of the UML command
# line. Exit codes: 0 pass or skipped, 1 fail.
set -euo pipefail
name="$1" image="$2" d="$3/ubdsync" zig="$4" here="$(cd "$(dirname "$0")" && pwd)"
shift 4
fail() { echo "boot check $name: fail: ubdsync: $*" >&2; [ ! -f "$d/log" ] || tail -n 8 "$d/log" | cut -c1-200 >&2; exit 1; }
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
trap 'rm -f "/dev/shm/podos-ubdsync.$$"' EXIT
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/root/init" "$here/ubdsync-init.c"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/slowcall" "$here/slowcall.c"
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

# slow PART DISK RULE...: the same with calls of the host that are slow or fail.
slow() {
	local part="$1" disk="$2"
	shift 2
	run=("$d/slowcall" "$d/trace" "$@" --)
	boot "$part" "$disk"; run=()
	ended "$part ($*)"
}
outs() { grep -cE '^go (fdatasync|sync_file_range) ' "$d/trace" || true; }

calls="" can=0
"$d/slowcall" "$d/trace" fdatasync:log -- true >/dev/null 2>&1 || can=$?
if [ "${UBDSYNC_CALLS:-}" != off ] && [ "$can" = 0 ]; then
	for disk in "$d/disk" "$d/cow,$d/disk"; do
		new
		# With no hold: a fast host takes 128 MiB in this time, and then a write
		# waits for the disk, as it must.
		extra+=(ubd.hold=0)
		slow lat "$disk" fdatasync:delay=2000
		unset "extra[-1]"
		read -r f r w <<<"$(line flush | sed -E 's/[^0-9]+/ /g')"
		[ "$f" -ge 1900 ] || fail "lat: the flush took $f ms: slowcall did not delay it"
		{ [ "$r" -lt 1000 ] && [ "$w" -lt 1000 ]; } || fail "lat: beside a flush of $f ms a read took $r ms and a write $w ms"
		calls="$calls beside a flush of $f ms the longest read took $r ms, the longest write $w ms;"
	done
	# The host call of a hold depends on the file system: this one, and a tmpfs.
	for at in "$d" /dev/shm; do
		disk="$at/podos-ubdsync.$$" fs="$(stat -f -c %T "$at" 2>/dev/null)"
		{ [ "$at" = "$d" ] || { [ "$fs" = tmpfs ] && [ "$(df -B1M --output=avail "$at" | tail -n 1)" -ge 1024 ]; }; } || continue
		new && mv "$d/disk" "$disk"
		slow hold "$disk" fdatasync:delay=300 sync_file_range:delay=300
		n="$(outs)"
		[ "$n" -ge 4 ] || fail "hold: $n calls of the host for 640 MiB of writes and two flushes"
		[ "$(line 'hold: flush:')" = "ubdsync: hold: flush: ok" ] || fail "hold: $(line 'hold: flush:')"
		# The first call comes before the first flush. When the guest's own flush
		# has another call than the write-out, only that of the write-out fails.
		out="$(sed -n '1s/^go \([a-z_]*\) .*/\1/p' "$d/trace")"
		# A host that slows down each writer at 64 MiB of dirty pages: at most half
		# of that may wait. (Colab: vm.dirty_ratio=2.)
		extra+=(ubd.host_dirty=64)
		slow hold "$disk" fdatasync:delay=50 sync_file_range:delay=50
		unset "extra[-1]"
		small="$(outs)"
		[ "$small" -ge 18 ] || fail "hold: $small calls of the host for 640 MiB, when it slows down writers at 64 MiB"
		for e in EIO ENODATA; do # ext4 and XFS keep ENODATA for a bad sector.
			slow hold "$disk" "$out:error=$e@1"
			[ "$(line 'hold: flush:')" != "ubdsync: hold: flush: ok" ] || fail "hold: $out() reported $e for a write, and the flush of the guest says ok"
			[ "$(line 'hold: flush again:')" = "ubdsync: hold: flush again: ok" ] || fail "hold: the error $e came two times"
		done
		rm -f "$disk"
		calls="$calls $n calls of the host for 640 MiB ($fs, $out), $small with small limits, EIO and ENODATA of one come with the next flush;"
	done
	new
	extra+=(ubd.host_dirty=256)
	slow flood "$d/disk" fdatasync:delay=1500 sync_file_range:delay=1500
	unset "extra[-1]"
	r="$(line flood: | tr -dc '0-9')"
	[ "$r" -lt 1000 ] || fail "flood: a read waited $r ms for held writes"
	slow order "$d/disk" fdatasync:log pwrite64:delay=5
	# Each block: its write, all of it, then its flush. More flushes do no harm.
	bad="$(awk '$2 == "pwrite64" && $5 == 4096 { if ($1 == "go" && $6 && !synced) bad++; open = $1 == "go"; synced = 0 }
		$1 == "go" && $2 == "fdatasync" { if (open) bad++; synced = 1; n++ } END { print bad + 0 + (n < 200) }' "$d/trace")"
	[ "$bad" = 0 ] || fail "order: $bad flushes and writes of the host out of order"
	slow lost "$d/disk" pwrite64:error=ENOSPC@5
	[ "$(grep -ac '^ubdsync: lost:' "$d/log")" = 1 ] && [ "$(line lost:)" = "ubdsync: lost: write 5: No space left on device" ] ||
		fail "lost: the host had no space for write 5: $(line lost:)"
	new
	mv "$d/disk" "$d/disk1" && new
	extra+=(ubd.host_dirty=64 "ubd1=$d/disk1")
	slow two "$d/disk" fdatasync:delay=50 sync_file_range:delay=50
	unset "extra[-1]" "extra[-1]"
	n="$(outs)"
	[ "$(line two:)" = "ubdsync: two: 0 bad" ] || fail "$(line two:)"
	[ "$n" -ge $((small * 3)) ] || fail "two: $n calls of the host for two disks, $small for one: they do not share the limit"
	rm -f "$d/disk1"
	calls="$calls beside 96 writers that are held back the longest read took $r ms; a flush starts after its writes; ENOSPC of a write comes back; two disks share the limit ($n calls);"
elif [ "${UBDSYNC_CALLS:-}" = require ]; then
	fail "UBDSYNC_CALLS=require, but the host cannot delay calls (slowcall: exit $can)"
else
	calls=" the calls of the host: skipped (no seccomp notifications, or UBDSYNC_CALLS=off);"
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
extra+=(ubd.pipe_sndbuf=1)
boot full "$d/disk"
unset "extra[-1]"
r="$(line full: | tr -dc '0-9')"
[ "${r:-99999}" -lt 3000 ] || fail "full: a write waited ${r:-for ever} ms beside reads of the same block"
new
boot again "$d/cow,$d/disk"; ended "again"
[ "$(line again:)" = "ubdsync: again: 0 bad" ] && grep -aq 'Restarting system' "$d/log" || fail "again: $(line again:)"
new
boot mix "$d/cow,$d/disk"; ended "mix"
grep -aq '^ubdsync: mix: .* 0 bad' "$d/log" || fail "$(line mix:)"
echo "boot check $name: ubdsync:$calls after SIGKILL the last flush is on the disk, with and without a COW file, and after a restart in place; with little room for requests the longest write took $r ms; $(line mix: | sed 's/^ubdsync: //')${extra[*]:+: ${extra[*]}}"
rm -rf "${d:?}"
