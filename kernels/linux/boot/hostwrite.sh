#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The write-back of hostfs (T-230, patch 0183): the bytes of a write() stay in the
# guest for some milliseconds. This checks that none gets lost, that the host gets no
# byte that the guest did not write, and that each byte stays with its file while the
# host changes the file or its name (T-270, T-271, T-274, patches 0180 to 0182).
# hostwrite-init.c, hostwrite-bytes.c, hostrandom-init.c, hostwrite-user.py.
#
#   kernels/linux/boot/hostwrite.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel. The boots:
#   log        the guest is killed at a random moment, HOSTWRITE_KILLS times (default
#              8): a file that grew has no hole, and the host has all that fsync(),
#              close() and rename() stand for. Then with "writethrough": all that a
#              write() stands for
#   held       the host holds the file for 6 s, and the guest is killed: what a program
#              wrote 2 s before is there
#   both       the guest and a program of the host write to one file, each to
#              slots of its own, and the host program is killed again and again
#   error      the host takes no more, by a limit for the size of a file: a write(),
#              fsync() or close() says so, and the kernel goes on
#   seen       the host has a line soon after the write(), with no close()
#   order      a file that grows, with many calls of fsync(), has no hole on the
#              host at any moment: a kill then leaves none
#   edges      a short write() beside older bytes sends nothing else to the host; a
#              line that the host adds to an open file is there or not, and never zeros
#   names      a look at the other name of a file does not cut it
#   times      a file keeps its time after close()
#   random     random calls of the guest and the host on one file, HOSTWRITE_SEEDS
#              seeds (default 2) of 15 s each
# HOSTWRITE_ONLY="NAME ...": these boots only, for work on one of them.
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/hostwrite"
d="$(realpath "$3/hostwrite")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)" words=("$@") kills="${HOSTWRITE_KILLS:-8}"
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Werror -o "$d/root/init" "$here/hostwrite-init.c" "$here/hostwrite-bytes.c"
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Werror -o "$d/random" "$here/hostrandom-init.c"
mkdir "$d/root2" && cp "$d/random" "$d/root2/init"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
(cd "$d/root2" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/random.cpio.gz"
fail() {
	grep -a '^host[a-z]*: ' "$log" >&2 || tail -n 8 "$log" | cut -c1-200 >&2
	echo "boot check $name: fail: hostwrite: $*" >&2
	exit 1
}
user() { said="$(python3 -I "$here/hostwrite-user.py" "$1" "$log" "$d/share")"; }
begin() { # begin NAME: an empty share and a new log
	log="$d/$1.log" rc=0 cpio=init
	rm -rf "$d/share" && mkdir "$d/share" && : >"$log"
}
# The kernel is the leader of its own group: a kill of the group leaves nothing of it.
# SIGXFSZ as most hosts have it: a parent that ignores it hides what the boot "error" does to the kernel (T-271).
start() {
	TMPDIR="$d/tmp" setsid env --default-signal=XFSZ "$image" mem=256M "$@" "${words[@]}" "hostfs=$d/share" "initrd=$d/$cpio.cpio.gz" \
		con0=fd:0,fd:1 con=null "uml_dir=$d/uml" umid=hostwrite panic=-1 </dev/null >"$log" 2>&1 &
	pid=$!
}
ends() { # the guest ends by itself, in 90 s
	(sleep "$((90 + ${HOSTWRITE_SECONDS:-0}))"; kill -KILL -- "-$pid") 2>/dev/null &
	local guard=$!
	wait "$pid" || rc=$?
	{ pkill -P "$guard"; kill "$guard" && wait "$guard"; } 2>/dev/null || true
	[ "$rc" = 0 ] && grep -aq 'PODOS-BOOT-OK' "$log"
}
trap '[ -z "${pid:-}" ] || kill -KILL -- "-$pid" 2>/dev/null || true' EXIT

boot_log() {
	for ((i = 0; i < kills + 2; i++)); do
		begin log
		through=()
		[ "$i" -lt "$kills" ] || through=(through=1)
		start mode=log "${through[@]}"
		for ((k = 0; k < 600; k++)); do ! grep -aq ': begins' "$log" || break; sleep 0.05; done
		sleep "$((RANDOM % 2)).$((RANDOM % 900 + 100))"
		{ kill -KILL -- "-$pid" && wait "$pid"; } 2>/dev/null || true
		user log || fail "kill $i ${through[*]}: $said"
		log_said="$said"
	done
}

boot_held() {
	begin held
	: >"$d/share/held"
	python3 -I "$here/hold-file.py" "$log" "$d/share/held" 6 keep 16 & k=$!
	start mode=held
	for ((i = 0; i < 600; i++)); do ! grep -aq ': begins' "$log" || break; sleep 0.05; done
	sleep 4.5
	{ kill -KILL -- "-$pid" && wait "$pid"; } 2>/dev/null || true
	wait "$k" || fail "held: nobody held the file"
	user held || fail "$said"
	held="$said"
	rm -f "$d/share/held"
}

boot_both() {
	begin both
	head -c 524288 /dev/zero >"$d/share/both"
	start mode=both
	user both & k=$!
	ends || fail "both: exit $rc"
	wait "$k" || fail "both: the program of the host did not run"
	user both-end || fail "$said"
	both="$said"
}

boot_error() {
	begin error
	start mode=error
	python3 -I "$here/limit-file.py" "$log" "$image" 1048576 hostwrite & k=$!
	ends || fail "error: exit $rc"
	wait "$k" || fail "error: nobody limited the files"
	cmp -s <(head -c 1048576 /dev/zero | tr '\0' x) "$d/share/full" || fail "error: the file does not have the bytes before the error"
	[ "$(stat -c %s "$d/share/after")" = 2097162 ] || fail "error: a file after the error is not whole"
}

boot_seen() {
	begin seen
	start mode=seen
	user seen || fail "seen: a line is here after $said"
	seen="$said"
	ends || fail "seen: exit $rc"
}

boot_order() {
	begin order
	start mode=order
	user order || fail "$said"
	order="$said"
	ends || fail "order: exit $rc"
}

boot_edges() {
	begin edges
	head -c 8192 /dev/zero | tr '\0' h >"$d/share/edge"
	short=()
	case "$name" in *inp*) short=(noshort=1) && echo "boot check $name: hostwrite: edges: the short write is not run: such a write() never ends on uml-inproc (T-272)" ;; esac
	start mode=edges "${short[@]}"
	user add & k=$!
	ends || fail "edges: exit $rc"
	wait "$k" || fail "edges: the host added no line"
}

boot_names() {
	begin names
	start mode=names
	ends || fail "names: exit $rc"
}

boot_times() {
	begin times
	start mode=times
	ends || fail "times: exit $rc"
}

boot_random() {
	local i
	for ((i = 1; i <= ${HOSTWRITE_SEEDS:-2}; i++)); do
		begin random
		cpio=random
		# Another seed for each run finds more in time. The line says which one it was.
		seed="${HOSTWRITE_SEED:-$((RANDOM * 32768 + RANDOM))}"
		start "seed=$seed" seconds="${HOSTWRITE_SECONDS:-15}"
		ends || fail "random: seed $seed: exit $rc"
		random="$(sed -n 's/^hostrandom: \([0-9]* rounds.*\)/\1/p' "$log" | tr -d '\r')"
	done
}

log_said="" held="" both="" random="" seen="" order=""
for b in ${HOSTWRITE_ONLY:-log held both error seen order edges names times random}; do "boot_$b"; done
[ -z "${HOSTWRITE_ONLY:-}" ] || { echo "boot check $name: hostwrite: only the boots $HOSTWRITE_ONLY ran, and passed${random:+; random: $random}${held:+; held: $held}"; exit 0; }
echo "boot check $name: hostwrite: $kills kills of the guest and 2 with writethrough, the last after $log_said; the guest and the host wrote to one file: $both; an error of the host reaches the program; a line is on the host after $seen at most; $order; random: $random${words[*]:+: ${words[*]}}"
rm -rf "${d:?}"
