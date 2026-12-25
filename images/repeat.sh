#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build an image two times and compare each file: the same inputs must give the
# same bytes (T-107).
#
#   images/repeat.sh IMAGE ARCH           two builds with images/build.sh
#   images/repeat.sh compare DIR1 DIR2    the comparison alone
#
# Each build has a work directory and a path of its own, so a path or a time of
# the build that gets into a file shows. The second build starts when the first
# one ends. The files of both stay in $PODOS_WORK/repeat-1/out and repeat-2/out.
# Needs what images/build.sh needs. Variables: PODOS_WORK (default .work/images).
# Exit codes: 0 the same bytes, 1 a build failed or a file differs, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/.." && pwd)"

# sums DIR: "SHA-256  NAME" of each file, from the files and not from SHA256SUMS.
sums() { (cd "$1" && find . -type f ! -name SHA256SUMS -printf '%P\0' | LC_ALL=C sort -z | xargs -0r sha256sum --); }

compare() {
	local a b
	a=$(sums "$1") b=$(sums "$2")
	[ -n "$a" ] || { echo "repeat.sh: no file in $1" >&2; return 1; }
	if [ "$a" != "$b" ]; then
		echo "repeat.sh: two builds of the same inputs differ (< the first, > the second):" >&2
		diff <(printf '%s\n' "$a") <(printf '%s\n' "$b") >&2 || true
		return 1
	fi
	printf '%s\n' "$a"
	echo "repeat.sh: $(printf '%s\n' "$a" | wc -l) files, the same bytes in both builds"
}

case "$#:${1:-}" in
3:compare) compare "$2" "$3" ;;
2:?*)
	work="${PODOS_WORK:-$repo/.work/images}"
	export PODOS_DL="${PODOS_DL:-$work/dl}"
	for n in 1 2; do
		rm -rf "${work:?}/repeat-$n"
		OUT='' PODOS_WORK="$work/repeat-$n" "$here/build.sh" "$1" "$2" all
	done
	compare "$work/repeat-1/out/$1-$2" "$work/repeat-2/out/$1-$2"
	;;
*) sed -n '3,14s/^# \{0,1\}//p' "$0" >&2; exit 64 ;;
esac
