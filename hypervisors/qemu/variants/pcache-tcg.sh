#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The verify mode of qemu-pcache over the TCG tests of upstream
# (check-pcache.sh runs it).
#
#   hypervisors/qemu/variants/pcache-tcg.sh DIST RELEASE ARCH
#
# The tests are tests/tcg/multiarch and tests/tcg/GUEST of the source tarball
# (DIST/../source), built static with the pinned Zig for each guest of the
# variant. Each program runs four times: with no cache, with an empty cache,
# with the warm cache, and with QEMU_PCACHE_VERIFY=1 (each block from the
# cache is translated again and compared). Each run must end with the same
# status. No block may differ from its new translation: no difference is
# expected, so none is ignored. A source that Zig does not build (a compiler
# flag of its own, glibc only) is left out; MIN_TESTS keeps the number.
# Exit codes: 0 pass, 1 a check failed, 64 usage.
set -euo pipefail
[ $# -eq 3 ] || { echo "usage: $0 DIST RELEASE ARCH" >&2; exit 64; }
dist=$(cd "$1" && pwd) release=$2 arch=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
. "$here/../pin.env"
. "$here/pcache.env"
. "$root/kernels/lib.sh"
MIN_TESTS=${MIN_TESTS:-10}	# for each guest

ensure_zig "$work"
zig=$work/zig/zig
export ZIG_GLOBAL_CACHE_DIR=$work/zc ZIG_LOCAL_CACHE_DIR=$work/zc
tar -xJf "$dist/../source/qemu-$PKG_VERSION.tar.xz" -C "$work" "qemu-$PKG_VERSION/tests/tcg"
tcg=$work/qemu-$PKG_VERSION/tests/tcg
# tb-link ends itself after 2 s. On a loaded machine that is a slow run, not a
# fault (T-135). The limit of one.sh is 60 s.
sed -i 's/alarm(2);/alarm(50);/' "$tcg/multiarch/tb-link.c"
grep -q 'alarm(50);' "$tcg/multiarch/tb-link.c" || die "tb-link.c of upstream has another alarm"

triple() {
	case $1 in
	arm) echo arm-linux-musleabihf ;;
	i386) echo x86-linux-musl ;;
	ppc64le) echo powerpc64le-linux-musl ;;
	ppc64) echo powerpc64-linux-musl ;;
	*) echo "$1-linux-musl" ;;
	esac
}

# one EMU TEST: the statuses of the four runs and the counters of the last.
cat >"$work/one.sh" <<'S'
emu=$1 t=$2 d=$(mktemp -d "$3/run.XXXXXX")
cd "$d" && mkdir -m 700 c
run() { timeout 60 "$emu" "$t" </dev/null >/dev/null 2>&1; echo $?; }
r="$(run)"
export QEMU_PCACHE=$d/c
r="$r $(run)"; r="$r $(run)"
export QEMU_PCACHE_VERIFY=1 QEMU_PCACHE_STATS=$d/s
r="$r $(run)"
touch s
echo "${t##*/} $r $(tr ' ' '\n' <s | awk -F= '{ n[$1] += $2 } END { print n["hit"] + 0, n["vok"] + 0, n["vbad"] + 0, n["err"] + 0 }')"
rm -rf "$d"
S

bad=0
for g in ${PKG_TARGETS//,/ }; do
	g=${g%-linux-user}
	tar -xzf "$dist/qemu-$g-$release-linux-$arch.tar.gz" -C "$work"
	mkdir -p "$work/t/$g"
	src=("$tcg"/multiarch/*.c)
	for f in "$tcg/$g"/*.c; do [ ! -f "$f" ] || src+=("$f"); done
	printf '%s\n' "${src[@]}" | xargs -P "$(nproc)" -I{} sh -c \
		'"$1" cc -target "$2" -static -O1 -w -fno-sanitize=undefined -I"$3/multiarch/libs" -I"$3/minilib" -o "$4/$(basename "$5" .c)" "$5" "$3/multiarch/libs/float_helpers.c" -lm -lpthread >/dev/null 2>&1 || rm -f "$4/$(basename "$5" .c)"' \
		sh "$zig" "$(triple "$g")" "$tcg" "$work/t/$g" {}
	find "$work/t/$g" -type f -perm -u+x | sort |
		xargs -P "$(nproc)" -I{} sh "$work/one.sh" "$work/bin/qemu-$g" {} "$work" >"$work/$g.txt"
	awk -v g="$g" -v min="$MIN_TESTS" '
		{ n++; hit += $6; ok += $7; vbad += $8; err += $9 }
		$2 != $3 || $2 != $4 || $2 != $5 { print "pcache-tcg: " g ": " $1 ": status " $2 " with no cache, then " $3 ", " $4 ", " $5; f = 1 }
		$8 + $9 > 0 { print "pcache-tcg: " g ": " $1 ": " $8 " blocks differ, " $9 " errors"; f = 1 }
		END {
			printf "pcache-tcg: %s: %d tests, %d blocks from the cache, %d equal to a new translation, %d differ, %d errors\n", g, n, hit, ok, vbad, err
			if (n < min) { print "pcache-tcg: " g ": less than " min " tests"; f = 1 }
			if (ok < 1000) { print "pcache-tcg: " g ": too few blocks"; f = 1 }
			exit f
		}' "$work/$g.txt" || bad=1
done
[ "$bad" = 0 ] || die "the cache gives another result or another translation (above)"
echo "check: qemu-pcache $release linux-$arch: the TCG tests of upstream pass with the cache, and no block differs"
