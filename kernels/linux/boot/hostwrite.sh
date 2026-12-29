#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Writes on hostfs while the name, the length or the place of the file on the host
# changes, or the host refuses them (T-270, T-271, T-274, patches 0180 to 0184;
# hostwrite-init.c, hostwrite-user.py).
#
#   kernels/linux/boot/hostwrite.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel. The boots:
#   error      the host takes no more, by a limit for the size of a file: a write(),
#              fsync() or close() says so, and the kernel goes on
#   edges      a short write() beside older bytes sends nothing else to the host; a
#              line that the host adds to an open file is there or not, and never zeros
#   names      a look at the other name of a file does not cut it
#   append     concurrent host and guest O_APPEND loses zero bytes (T-230, 0185)
#   fuzz       random pwrite/append/mmap/truncate/rename/hardlink rounds (hostwrite-fuzz.c)
# HOSTWRITE_ONLY="NAME ...": these boots only, for work on one of them.
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/hostwrite"
d="$(realpath "$3/hostwrite")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)" words=("$@")
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Werror -o "$d/root/init" "$here/hostwrite-init.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Werror -o "$d/root/init" "$here/hostwrite-fuzz.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/fuzz.cpio.gz"
fail() {
	grep -a '^hostwrite: ' "$log" >&2 || tail -n 8 "$log" | cut -c1-200 >&2
	echo "boot check $name: fail: hostwrite: $*" >&2
	exit 1
}
user() { python3 -I "$here/hostwrite-user.py" "$1" "$log" "$d/share"; }
begin() { # begin NAME: an empty share and a new log
	log="$d/$1.log" rc=0
	rm -rf "$d/share" && mkdir "$d/share" && : >"$log"
}
# The kernel is the leader of its own group: a kill of the group leaves nothing of it.
# SIGXFSZ as most hosts have it: a parent that ignores it hides what the boot "error" does to the kernel (T-271).
start() {
	TMPDIR="$d/tmp" setsid env --default-signal=XFSZ "$image" mem=256M "$@" "${words[@]}" "hostfs=$d/share" "initrd=$d/${initrd:-init.cpio.gz}" \
		con0=fd:0,fd:1 con=null "uml_dir=$d/uml" umid=hostwrite panic=-1 </dev/null >"$log" 2>&1 &
	pid=$!
}
ends() { # the guest ends by itself, in 90 s
	(sleep 90; kill -KILL -- "-$pid") 2>/dev/null &
	local guard=$!
	wait "$pid" || rc=$?
	{ pkill -P "$guard"; kill "$guard" && wait "$guard"; } 2>/dev/null || true
	[ "$rc" = 0 ] && grep -aq 'PODOS-BOOT-OK' "$log"
}
trap '[ -z "${pid:-}" ] || kill -KILL -- "-$pid" 2>/dev/null || true' EXIT

boot_error() {
	begin error
	start mode=error
	python3 -I "$here/limit-file.py" "$log" "$image" 1048576 hostwrite & k=$!
	ends || fail "error: exit $rc"
	wait "$k" || fail "error: nobody limited the files"
	cmp -s <(head -c 1048576 /dev/zero | tr '\0' x) "$d/share/full" || fail "error: the file does not have the bytes before the error"
	[ "$(stat -c %s "$d/share/after")" = 2097162 ] || fail "error: a file after the error is not whole"
}

boot_edges() {
	begin edges
	head -c 8192 /dev/zero | tr '\0' h >"$d/share/edge"
	printf out >"$d/share/out"
	start mode=edges
	user add & k=$!
	ends || fail "edges: exit $rc"
	wait "$k" || fail "edges: the host added no line"
	[ "$(cat "$d/out")" = out ] || fail "edges: the guest wrote to a file outside the share"
}

boot_names() {
	begin names
	start mode=names
	ends || fail "names: exit $rc"
}

boot_append() {
	begin append
	start mode=append
	user append & k=$!
	ends || fail "append: exit $rc"
	wait "$k" || fail "append: the host did not finish appending"
	python3 -I -c '
import sys
data = open(sys.argv[1], "rb").read()
lines = data.splitlines()
g = [l for l in lines if l.startswith(b"G") and len(l) == 9]
h = [l for l in lines if l.startswith(b"H") and len(l) == 9]
want_g = [f"G{i:08d}".encode() for i in range(1000)]
want_h = [f"H{i:08d}".encode() for i in range(1000)]
if len(data) != 20000 or len(lines) != 2000 or g != want_g or h != want_h:
    print(f"append: {len(data)} bytes, {len(lines)} lines, g={len(g)}/1000, h={len(h)}/1000", file=sys.stderr)
    sys.exit(1)
' "$d/share/race" || fail "append: concurrent host and guest O_APPEND lost or reordered bytes"
}

boot_fuzz() {
	begin fuzz
	initrd="fuzz.cpio.gz" start seconds="${HOSTWRITE_FUZZ_S:-5}" seed=42
	ends || fail "fuzz: exit $rc"
}

for b in ${HOSTWRITE_ONLY:-error edges names append fuzz}; do "boot_$b"; done
[ -z "${HOSTWRITE_ONLY:-}" ] || { echo "boot check $name: hostwrite: only the boots $HOSTWRITE_ONLY ran, and passed"; exit 0; }
echo "boot check $name: hostwrite: an error of the host reaches the program; a line of the host, a rename and a second name leave each byte where it belongs${words[*]:+: ${words[*]}}"
rm -rf "${d:?}"
