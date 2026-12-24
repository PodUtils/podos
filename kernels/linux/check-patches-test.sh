#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The table test of check-patches.sh: each case makes one fault in a small
# tree and names the text that the check must print.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
bad=0

# run NAME TEXT: TEXT empty: the check must pass; else it must fail with TEXT.
run() {
	if out="$(sh "$here/check-patches.sh" "$d/t" 2>&1)"; then rc=0; else rc=$?; fi
	if [ -z "$2" ]; then
		[ "$rc" = 0 ] && [ -z "$out" ] && return 0
	elif [ "$rc" = 1 ] && [ "$(echo "$out" | wc -l)" = 1 ] && echo "$out" | grep -qF "$2"; then
		return 0
	fi
	echo "check-patches-test: $1: exit $rc: ${out:-no output}" >&2
	bad=1
}
tree() {
	rm -rf "$d/t"
	mkdir -p "$d/t/targets" "$d/t/patches/v/sub"
	for p in v/0001-a v/0002-b v/sub/0001-c v/sub/0002-d v/0009-old; do : >"$d/t/patches/$p.patch"; done
	echo 'PATCHES="v/0001-a.patch v/0002-b.patch"' >"$d/t/targets/one.env"
	echo 'PATCHES="v/0001-a.patch v/sub/0001-c.patch v/sub/0002-d.patch"' >"$d/t/targets/two.env"
	echo 'SRC_NAME=x' >"$d/t/targets/none.env"
	printf '# text\n\nv/0009-old.patch the reason\n' >"$d/t/patches/unused.list"
}

tree; run "a good tree" ""
# A script took 0002 out of a list, and with it the 0002 of a subdirectory.
tree; sed -i 's| v/sub/0002-d.patch||' "$d/t/targets/two.env"; run "a patch fell out of a list" "in no target list and not in patches/unused.list: patches/v/sub/0002-d.patch"
tree; rm "$d/t/patches/v/0002-b.patch"; run "a listed file is not there" "targets/one.env: no such file: patches/v/0002-b.patch"
tree; sed -i 's|b.patch"|b.patch v/0002-b.patch"|' "$d/t/targets/one.env"; run "a patch two times" "lists a patch two times: v/0002-b.patch"
tree; echo "v/0009-old.patch" >"$d/t/patches/unused.list"; run "no reason" "no reason: v/0009-old.patch"
tree; rm "$d/t/patches/v/0009-old.patch"; run "a stale line" "unused.list: no such file: v/0009-old.patch"
tree; echo "v/0001-a.patch in use" >>"$d/t/patches/unused.list"; run "a line for a patch in use" "a target lists this file: v/0001-a.patch"
tree; rm "$d/t/patches/unused.list"; run "no list" "patches/v/0009-old.patch"
exit "$bad"
