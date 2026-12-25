#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The cases of zig-retry.c, with a stub in place of zig.
#
#   kernels/unkernel/tools/zig-retry-test.sh CC...    for example: cc, or zig cc
#
# Exit codes: 0 all pass, 1 a case failed, 64 usage.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ $# -gt 0 ] || { echo "usage: $0 CC..." >&2; exit 64; }
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
"$@" -D_GNU_SOURCE -DZIG_REAL="\"$t/stub\"" -Wall -Werror -O2 -o "$t/zig" "$here/zig-retry.c"
# stub: the Nth run prints the file N and ends with the code in N.rc.
cat >"$t/stub" <<'S'
#!/bin/sh
d=$(dirname "$0"); n=$(($(cat "$d/runs") + 1)); echo "$n" >"$d/runs"
echo "out $*"; cat "$d/$n" >&2; [ "$(cat "$d/$n.rc")" != kill ] || kill -9 $$; exit "$(cat "$d/$n.rc")"
S
chmod +x "$t/stub"
lost='LLVM failed to parse: No available targets are compatible with triple "aarch64"'
bad=0
# case NAME RC RUNS TEXT1 RC1 TEXT2 RC2 ARGUMENT...
check() {
	local name=$1 rc=$2 runs=$3 got=0
	echo 0 >"$t/runs"
	printf '%s\n' "$4" >"$t/1"; echo "$5" >"$t/1.rc"
	printf '%s\n' "$6" >"$t/2"; echo "$7" >"$t/2.rc"
	shift 7
	"$t/zig" "$@" >"$t/out" 2>"$t/err" || got=$?
	if [ "$got $(cat "$t/runs")" = "$rc $runs" ] && grep -qF "$(cat "$t/1")" "$t/err" && grep -qxF "out $*" "$t/out" &&
		[ "$(grep -c 'the second try' "$t/err")" = $((runs - 1)) ]; then echo "zig-retry: $name: pass"
	else echo "zig-retry: $name: FAIL: exit $got after $(cat "$t/runs") runs"; cat "$t/err"; bad=1; fi
}
check "no fault" 0 1 "a warning" 0 "" 0 cc "a b" -o x
check "another fault ends at once" 1 1 "error: undefined symbol" 1 "" 0 cc a.c
check "a lost target, then good" 0 2 "$lost" 1 "fine" 0 cc a.c
check "a lost target two times" 1 2 "$lost" 1 "$lost" 1 cc a.c
check "the text with no fault" 0 1 "$lost" 0 "" 0 cc a.c
check "stdin is gone" 1 1 "$lost" 1 "" 0 cc -x c -
check "a signal" 137 1 "x" kill "" 0 cc a.c
check "the text across two reads" 0 2 "$(head -c 4080 /dev/zero | tr '\0' x)$lost" 1 "" 0 cc a.c
exit "$bad"
