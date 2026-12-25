#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The console and hostfs of the UML targets (T-207, patch 0140). A host thread
# writes to the files of the host, because the host can hold a writer up for a
# minute. This checks what goes wrong when a thread does it (hostjob-init.c).
#
#   kernels/linux/boot/hostjob.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel. The boots:
#   burst      1 MiB to a console that is a file, and the host holds that file at
#              first: each line arrives, in order
#   printk     300 lines of the kernel, while a program floods the console and the
#              host holds its file: each line arrives
#   panic      5 panics: each line of the kernel log before them arrives
#   files      a truncate beside a write-back leaves the file short, and a file
#              has the data of a copy in memory after 1500 changes, with mmap()
#              and without
#   held       the host holds the file of the console, then one on hostfs: the
#              clock of each guest CPU goes on
#   holes      the same while the host holds up a hole in the memory file, which
#              gives free memory back (T-178, patch 0143)
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/hostjob"
d="$(realpath "$3/hostjob")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)" words=("$@")
under=() mem=""
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp" "$d/share"
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Werror -o "$d/root/init" "$here/hostjob-init.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
fail() {
	grep -a '^hostjob: ' "$log" >&2 || tail -n 8 "$log" | cut -c1-200 >&2
	echo "boot check $name: fail: hostjob: $*" >&2
	exit 1
}
boot() { # boot WORDS...: one guest; rc is its exit code
	rc=0
	env TMPDIR="$d/tmp" timeout -k 10 180 "${under[@]}" "$image" mem="${mem:-256M}" "$@" "${words[@]}" "hostfs=$d/share" "initrd=$d/init.cpio.gz" \
		con0=fd:0,fd:1 con=null "uml_dir=$d/uml" umid=hostjob panic=-1 </dev/null >"$log" 2>&1 || rc=$?
}
held_boot() { # held_boot FILE SECONDS WORDS...: the host holds FILE from the line "begins" on
	local k keep=()
	[ "$1" != "$log" ] || keep=(keep)
	: >"$log" && : >"$1"
	python3 -I "$here/hold-file.py" "$log" "$1" "$2" "${keep[@]}" &
	k=$!
	boot "${@:3}"
	wait "$k" || fail "the program that holds the file did not see the start"
	# Behind the output is a hole, and then what held the file
	truncate -s "$(python3 -I -c 'import os, sys; print(os.lseek(os.open(sys.argv[1], 0), 0, os.SEEK_HOLE))' "$log")" "$log"
}
ok() { [ "$rc" = 0 ] && grep -aq 'PODOS-BOOT-OK' "$log"; }

log="$d/burst.log"
held_boot "$log" 6 mode=burst
grep -a '^L[0-9]\{6\} 0\{56\}.$' "$log" | cut -c2-7 >"$d/lines" || true
cmp -s "$d/lines" <(seq -f %06g 0 16383) || fail "burst: $(wc -l <"$d/lines") of 16384 lines arrived whole, or not in order"
ok || fail "burst: exit $rc"

log="$d/printk.log"
held_boot "$log" 5 mode=printk printk.devkmsg=on
n="$(grep -ao 'P[0-9]\{5\} 0\{60\}' "$log" | sort -u | wc -l)"
[ "$n" = 300 ] || fail "printk: $n of 300 lines arrived beside a program that floods the console"
ok || fail "printk: exit $rc"

log="$d/panic.log"
for i in 1 2 3 4 5; do
	# It ends with SIGABRT, and the shell would say so
	{ boot mode=panic printk.devkmsg=on; } 2>/dev/null
	n="$(grep -ac 'K[0-9]\{5\} 0\{60\}' "$log" || true)"
	{ [ "$n" = 300 ] && grep -aq 'Kernel panic - not syncing: Attempted to kill init' "$log"; } || fail "panic, boot $i: $n of 300 lines arrived"
done

log="$d/files.log"
boot mode=files
ok || fail "files: exit $rc"
long="$(find "$d/share/cut" -type f -size +0 | wc -l)"
[ "$long" = 0 ] || fail "files: $long of 400 files are long again after a truncate to 0"

said=""
for what in console hostfs; do
	log="$d/held-$what.log"
	if [ "$what" = console ]; then held_boot "$log" 8 mode=held what=console; else held_boot "$d/share/held" 8 mode=held; fi
	ok || fail "held: $what: exit $rc"
	said="$said; $what: $(sed -n 's/.*hostjob: held: .*stood still for \([0-9]*\) ms.*/\1 ms/p' "$log" | tail -n 1)"
done

log="$d/holes.log" can=0
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/slowcall" "$here/slowcall.c"
"$d/slowcall" "$d/calls" fallocate:hold=1@1 -- true >/dev/null 2>&1 || can=$?
if [ "$can" = 0 ]; then
	under=("$d/slowcall" "$d/calls" fallocate:hold=4000@3 --) mem=640M
	boot mode=holes
	ok || fail "holes: exit $rc"
	[ "$(grep -c '^do fallocate' "$d/calls")" -ge 3 ] || fail "holes: no memory went back to the host"
	said="$said; a hole: $(sed -n 's/.*hostjob: held: .*stood still for \([0-9]*\) ms.*/\1 ms/p' "$log" | tail -n 1)"
else
	said="$said; a hole: not run, this host cannot hold up a call"
fi
echo "boot check $name: hostjob: 16384 lines in a burst, 300 lines of printk beside a flood, 5 panics, 400 truncates and 2 times 1500 changes of a file; the longest stop of a clock while the host held the file${said/;/:}${words[*]:+: ${words[*]}}"
rm -rf "${d:?}"
