#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The memory guard of uml-inproc (um-memory) against a host with as much
# memory as each test wants (guard-host.py). Needs user namespaces and python3
# on the host; no root, no container.
#
#   kernels/linux/boot/check-guard.sh IMAGE WORKDIR ZIG [TEST...]
#
# Each test of guard-tests.txt is one boot. It says what the host has, what the
# programs of the guest do, who has to be ended, and what the host has to keep.
# "Dry": the host had nothing left, and a real one ends a program of its own
# choice then. That is always a fault. The console and the numbers of each test
# are in WORKDIR/guard/TEST.log.
# GUARD_EXT4: an empty ext4 for the tests that need one, where the host has no
# mkfs.ext4. GUARD_CPUS (2), GUARD_TIMEOUT (150 s a test).
# Exit codes: 0 pass, 1 fail, 64 usage, 77 the host has no user namespaces.
set -euo pipefail
[ $# -ge 3 ] || { echo "usage: $0 IMAGE WORKDIR ZIG [TEST...]" >&2; exit 64; }
image="$(realpath "$1")" zig="$3"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$2/guard" && dir="$(realpath "$2/guard")"
shift 3
unshare -Urmpf --mount-proc true 2>/dev/null || { echo "check-guard: skipped: no user namespaces"; exit 77; }
tests="$here/guard-tests.txt"
[ $# -gt 0 ] || mapfile -t names < <(sed -n 's/^= \([a-z0-9-]*\) .*/\1/p' "$tests")
[ $# -eq 0 ] || names=("$@")
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Wextra -o "$dir/init" "$here/guard.c"
[ -f "$dir/disk.img" ] || truncate -s 8G "$dir/disk.img"
cp "$image" "$dir/linux" && chmod 755 "$dir/linux"

# ext4 FILE: an empty file system of 4 GiB, made here or copied from GUARD_EXT4
ext4() {
	if [ -n "${GUARD_EXT4:-}" ]; then cp --sparse=always "$GUARD_EXT4" "$1"; return; fi
	PATH="$PATH:/usr/sbin:/sbin" command -v mkfs.ext4 >/dev/null || return 1
	truncate -s 4G "$1" && PATH="$PATH:/usr/sbin:/sbin" mkfs.ext4 -q -F "$1"
}

bad=0
for t in "${names[@]}"; do
	head="$(grep "^= $t " "$tests")" || { echo "check-guard: no test $t" >&2; exit 64; }
	# = NAME TOTAL FREE MEM ENDS KEEP [KEY=VALUE...]
	read -r _ name total free mem ends keep words <<<"$head"
	rm -rf "${dir:?}/$t" && mkdir -p "$dir/$t/run"
	cp "$dir/init" "$dir/$t/init"
	sed -n "/^= $t /,/^= /p" "$tests" | sed '1d;/^= /d' >"$dir/$t/script"
	log="$dir/$t.log" rc=0
	given="" most="" after=""
	keys=("initrd=$dir/$t/init.cpio") args=()
	for w in $words; do case "$w" in view=* | stale=*) keys+=("$w") ;; given=*) given="${w#given=}" ;; most=*) most="${w#most=}" ;; after=*) after="${w#after=}" ;; ext4) args+=("ubd1=$dir/$t/ext4.img") ;; *) args+=("$w") ;; esac; done
	if [[ " $words " == *" ext4 "* ]] && ! ext4 "$dir/$t/ext4.img"; then
		echo "guard skipped $t: no mkfs.ext4 on this host, and no GUARD_EXT4"
		continue
	fi
	timeout -k 5 "${GUARD_TIMEOUT:-150}" unshare -Urmpf --mount-proc python3 -I "$here/guard-host.py" "$log" "$total" "$free" "${keys[@]}" -- \
		"$dir/linux" "mem=${mem}M" ncpus="${GUARD_CPUS:-2}" initrd="$dir/$t/init.cpio" "ubd0r=$dir/disk.img" con0=fd:0,fd:1 con=null \
		uml_dir="$dir/$t/run" umid=guard panic=-1 "${args[@]}" >"$dir/$t/out" 2>&1 || rc=$?
	line="$(grep -a '^host: ' "$dir/$t/out" | tail -n 1)" || true
	ended="$(sed -n 's/.*guard: ended \([^ ]*\) .*/\1/p' "$log" | sort | paste -sd' ')"
	least="$(sed -n 's/^host: least=\(-\{0,1\}[0-9]*\) .*/\1/p' <<<"$line")" dry="$(sed -n 's/.* dry=\([0-9]*\) .*/\1/p' <<<"$line")"
	why=""
	grep -aq 'guard: end$' "$log" || why="$why the guest did not come to its end (exit $rc);"
	if [ -n "$after" ]; then
		now="$(sed -n 's/.* least-after=\(-\{0,1\}[0-9]*\) .*/\1/p' <<<"$line")"
		[ "${now:--1}" -ge "$after" ] || why="$why the host had ${now:-nothing} afterwards, not $after MiB;"
	else
		[ "${dry:-1}" = 0 ] || why="$why the host was dry;"
	fi
	[ "${least:--1}" -ge "$keep" ] || why="$why the host kept ${least:-nothing}, not $keep MiB;"
	grep -Eqx -- "${ends//_/ }" <<<"${ended:-nobody}" || why="$why ended: ${ended:-nobody}, right is ${ends//_/ };"
	if [ -n "$given" ]; then
		back="$(sed -n 's/.*guard: given \([0-9]*\) MiB.*/\1/p' "$log" | awk 'NR == 1 { a = $1 } { b = $1 } END { print b - a }')"
		line="$line given=$back"
		[ "$back" -le "$given" ] || why="$why $back MiB of page cache went back, at most $given are right;"
	fi
	if [ -n "$most" ]; then
		read -r round call < <(sed -n 's/.*the longest round \([0-9]*\) ms.*/\1/p; s/.*time: [0-9]*, the longest \([0-9]*\) ms.*/\1/p' "$log" | tail -n 2 | paste -sd' ') || true
		line="$line longest-round=$round longest-call=$call"
		[ "${round:-99999}" -le "$most" ] && [ "${call:-99999}" -le "$most" ] || why="$why a round took ${round:-?} ms, a call ${call:-?} ms, at most $most are right;"
	fi
	rm -f "$dir/$t/ext4.img"
	if [ -z "$why" ]; then r=ok; else r=FAIL bad=$((bad + 1)); fi
	echo "guard $r $t: ended ${ended:-nobody}; $line${why:+ --$why}"
done
echo "check-guard: $bad of ${#names[@]} failed"
[ "$bad" = 0 ]
