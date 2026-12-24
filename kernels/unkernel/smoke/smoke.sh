#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Smoke test of an unkernel bundle: boot the Debian image under Node with a
# host directory on kw9p, and check the release (-podos), the top-byte-ignore
# of kwemu (tbi.c) and the 9p negative-dentry lag (lag.c, negtimeout=0). The
# guest waits up to 10 s for kw9p to mount the share before the checks. A
# second boot adds kw.cache=12 to the command line of the first and checks
# that the kernel takes it: the caches of kwemu can grow from 9 to 12 MiB, so
# the kernel lends 2816 KiB of the reserve to the guest. A third one has
# kw.cache=build (the runner of podvm): the caches can grow to 24 MiB.
#
#   kernels/unkernel/smoke/smoke.sh SRC BUNDLE IMAGE ZIG WORKDIR
#
# SRC is the upstream checkout (its js/cli.ts runs the bundle); node must be
# on PATH. Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail

[ $# -eq 5 ] || { echo "usage: $0 SRC BUNDLE IMAGE ZIG WORKDIR" >&2; exit 64; }
src="$1" bundle="$2" image="$3" zig="$4" dir="$5/smoke"
here="$(cd "$(dirname "$0")" && pwd)"
# A file that the host makes must show in the guest well within the 1 s
# of metatimeout.
max_lag_ms=200

rm -rf "$dir" && mkdir -p "$dir/share"
for p in tbi lag; do
	"$zig" cc -target aarch64-linux-musl -static -O2 -o "$dir/share/$p" "$here/$p.c"
done
# The host side of lag.c: make share/x as soon as the guest makes share/ready.
(
	for _ in $(seq 1 30000); do
		[ -e "$dir/share/ready" ] && { : >"$dir/share/x"; exit 0; }
		sleep 0.01
	done
) &
watcher=$!

set +e
(cd "$src" && timeout 600 node js/cli.ts --kernel "$bundle" --distro "$image" --user root \
	--mount "$dir/share:/mnt/share" --timeout 500 \
	--input "for i in \$(seq 100); do [ -x /mnt/share/tbi ] && break; sleep 0.1; done; uname -r; echo \"cmdline: \$(cat /proc/cmdline)\"; /mnt/share/tbi; /mnt/share/lag /mnt/share; echo SMOKE-DONE; poweroff -f
") </dev/null >"$dir/console.log" 2>&1
rc=$?
set -e
kill "$watcher" 2>/dev/null || true
# Drop the carriage returns and the terminal escape sequences of the shell.
log="$(tr -d '\r' <"$dir/console.log" | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g')"

bad=0
check() { # check NAME PATTERN
	if grep -Eaq "$2" <<<"$log"; then echo "smoke: $1: pass"; else echo "smoke: $1: fail" >&2; bad=1; fi
}
check "release ends in -podos" '^7\.[0-9]+\.[0-9]+-podos'
check "kwemu top-byte-ignore" '^tbi-ok 42'
check "the guest reached the end" '^SMOKE-DONE'
lag="$(grep -aoE '^lag-ms [0-9.]+' <<<"$log" | awk '{print $2}' | sed -n 1p || true)"
if [ -n "$lag" ] && awk -v l="$lag" -v m="$max_lag_ms" 'BEGIN { exit !(l < m) }'; then
	echo "smoke: 9p lag ${lag} ms (limit ${max_lag_ms} ms): pass"
else
	echo "smoke: 9p lag '${lag:-none}' ms (limit ${max_lag_ms} ms): fail" >&2
	bad=1
fi
# More boots: the command line of the first without kw.user (cli.ts appends
# it again), plus a kw.cache=.
base="$(grep -aoE '^cmdline: .*' <<<"$log" | sed -n 1p | sed -E 's/^cmdline: //; s/ ?kw\.user=[^ ]*//')"
cache() { # cache VALUE PATTERN: the kernel takes VALUE, and a line has PATTERN
	local text
	set +e
	(cd "$src" && timeout 600 node js/cli.ts --kernel "$bundle" --distro "$image" --user root \
		--append "$base kw.cache=$1" --timeout 300 \
		--input "dmesg | grep -e 'cma-reserved' -e 'kw.cache'; grep 'kw cache' /proc/cpuinfo; echo CACHE-DONE; poweroff -f
") </dev/null >"$dir/console-cache.log" 2>&1
	set -e
	text="$(tr -d '\r' <"$dir/console-cache.log" | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g')"
	if [ -n "$base" ] && grep -Eaq "$2" <<<"$text" && ! grep -aqE 'kw.cache: ignoring|not used' <<<"$text"; then
		echo "smoke: kw.cache=$1: pass"
	else
		echo "smoke: kw.cache=$1: fail; the last console lines:" >&2
		tail -n 15 <<<"$text" >&2
		bad=1
	fi
}
cache 12 ' 2816K cma-reserved'
cache build 'kw cache[[:space:]]*: [0-9]+ of 24 MiB'
if [ "$bad" != 0 ]; then
	echo "smoke: fail (node exit $rc); the last console lines:" >&2
	tail -n 30 <<<"$log" >&2
	exit 1
fi
echo "smoke: pass"
