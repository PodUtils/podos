#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check over the network that each pin of the kernel targets still answers:
# each *_URL of a pin file (an HTTP HEAD that follows redirects, else a GET
# of one byte), and each commit (a fetch of the commit object alone). The SHA-256 of each file is
# checked when a build fetches it (kernels/lib.sh fetch).
#
#   scripts/check-pins.sh
#
# Exit codes: 0 every pin answers, 1 a pin does not, 64 usage.
set -u

[ "$#" -eq 0 ] || { echo "usage: $0" >&2; exit 64; }
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
fail=0

head_ok() { # head_ok URL: 0 when the URL answers 200 after redirects
	code=$(curl -qsS -o /dev/null -w '%{http_code}' -I -L --retry 3 --max-time 60 "$1") || code=000
	[ "$code" = 200 ] && return 0
	# Some stores sign a redirect for GET only (the assets of a release on
	# objects.githubusercontent.com refuse HEAD with 401): get one byte.
	code=$(curl -qsS -o /dev/null -w '%{http_code}' -r 0-0 -L --retry 3 --max-time 60 "$1") || code=000
	[ "$code" = 200 ] || [ "$code" = 206 ]
}

commit_ok() { # commit_ok REPO-URL SHA: fetch the commit object only
	t=$(mktemp -d) || return 1
	git -C "$t" init -q --bare &&
		git -C "$t" fetch -q --depth 1 --filter=tree:0 "$1" "$2" 2>/dev/null &&
		[ "$(git -C "$t" rev-parse FETCH_HEAD)" = "$2" ]
	rc=$?
	rm -rf "$t"
	return "$rc"
}

for f in kernels/toolchain.env kernels/unkernel/pin.env kernels/lkl/pin.env kernels/linux/boot/qemu.env \
	kernels/linux/targets/*.env; do
	# Each file is a plain list of NAME=VALUE lines (and comments).
	urls=$(grep -E '^[A-Z0-9_]+_URL=' "$f" | sed 's/^[A-Z0-9_]*_URL=//')
	kind=$(sed -n 's/^SRC_KIND=//p' "$f")
	for u in $urls; do
		if [ "$kind" = git ] && grep -q "^SRC_URL=$u$" "$f"; then
			c=$(sed -n 's/^SRC_COMMIT=//p' "$f")
			if commit_ok "$u" "$c"; then echo "pin: $f: $u $c: ok"; else echo "check-pins: $f: no commit $c in $u" >&2; fail=1; fi
		elif head_ok "$u"; then
			echo "pin: $f: $u: ok"
		else
			echo "check-pins: $f: $u does not answer 200" >&2
			fail=1
		fi
	done
	for p in UNKERNEL LKL; do
		repo=$(sed -n "s/^${p}_REPO=//p" "$f")
		[ -n "$repo" ] || continue
		c=$(sed -n "s/^${p}_COMMIT=//p" "$f")
		if commit_ok "$repo" "$c"; then echo "pin: $f: $repo $c: ok"; else echo "check-pins: $f: no commit $c in $repo" >&2; fail=1; fi
	done
done
# The hypervisors (hypervisors/*/pin.env): each tarball and signature URL,
# and each pinned commit of a git source.
for f in hypervisors/*/pin.env; do
	for u in $(grep -E '^[A-Z0-9_]+_(TARBALL|SIGNATURE)=' "$f" | sed 's/^[A-Z0-9_]*=//'); do
		if head_ok "$u"; then echo "pin: $f: $u: ok"; else echo "check-pins: $f: $u does not answer 200" >&2; fail=1; fi
	done
	for p in $(grep -oE '^[A-Z0-9_]+_COMMIT=' "$f" | sed 's/_COMMIT=$//'); do
		r=$(sed -n "s/^${p}_REPO=//p" "$f")
		c=$(sed -n "s/^${p}_COMMIT=//p" "$f")
		t=$(sed -n "s/^${p}_REF=//p" "$f")
		[ -n "$r" ] || continue
		if [ -n "$t" ]; then
			# A tag pin: the peeled commit of the tag (git ls-remote also works
			# on a server of dumb HTTP, which cannot fetch by commit).
			got=$(git ls-remote "$r" "refs/tags/$t^{}" "refs/tags/$t" 2>/dev/null | sort -k2 | tail -1 | cut -f1)
			if [ "$got" = "$c" ]; then echo "pin: $f: $r $t = $c: ok"; else echo "check-pins: $f: $t of $r is ${got:-missing}, not $c" >&2; fail=1; fi
		elif commit_ok "$r" "$c"; then echo "pin: $f: $r $c: ok"; else echo "check-pins: $f: no commit $c in $r" >&2; fail=1; fi
	done
done
exit "$fail"
