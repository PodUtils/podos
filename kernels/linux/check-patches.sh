#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Compare the patch files with the patch lists of the targets. It needs no
# build and no network.
#
#   kernels/linux/check-patches.sh [DIR]     (DIR: default this directory)
#
# It fails for each of these:
#   - a target lists a file that does not exist, or lists a file two times
#   - a file of patches/ is in no list of a target and not in
#     patches/unused.list: a patch that fell out of a list by mistake
#   - a line of patches/unused.list has no reason, or names a file that does
#     not exist or that a target lists
# It cannot see that one of two targets lost a patch that the other still
# lists.
#
# Exit codes: 0 the lists agree, 1 a fault (one line each).
set -eu
cd "${1:-$(dirname "$0")}"
export LC_ALL=C
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

find patches -type f -name '*.patch' | sed 's|^patches/||' | sort >"$tmp/files"
: >"$tmp/listed"
for t in targets/*.env; do
	# The target file is shell: PATCHES can stand on more than one line.
	# shellcheck disable=SC1090,SC2086
	(PATCHES=""; . "./$t"; for p in $PATCHES; do echo "$p"; done) >"$tmp/one"
	sort "$tmp/one" | uniq -d | sed "s|^|$t: lists a patch two times: |"
	sort -u "$tmp/one" | comm -23 - "$tmp/files" | sed "s|^|$t: no such file: patches/|"
	cat "$tmp/one" >>"$tmp/listed"
done >"$tmp/out"
sort -u -o "$tmp/listed" "$tmp/listed"

list=patches/unused.list
: >"$tmp/unused"
[ ! -f "$list" ] || grep -v -E '^(#|[[:space:]]*$)' "$list" >"$tmp/lines" || true
if [ -s "$tmp/lines" ]; then
	awk -v l="$list" 'NF < 2 { print l ": no reason: " $1 }' "$tmp/lines" >>"$tmp/out"
	awk '{ print $1 }' "$tmp/lines" | sort -u >"$tmp/unused"
	comm -23 "$tmp/unused" "$tmp/files" | sed "s|^|$list: no such file: |" >>"$tmp/out"
	comm -12 "$tmp/unused" "$tmp/listed" | sed "s|^|$list: a target lists this file: |" >>"$tmp/out"
fi
sort -u "$tmp/listed" "$tmp/unused" | comm -13 - "$tmp/files" |
	sed "s|^|in no target list and not in $list: patches/|" >>"$tmp/out"

[ -s "$tmp/out" ] || exit 0
sed 's/^/check-patches: /' "$tmp/out" >&2
exit 1
