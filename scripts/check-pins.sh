#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check over the network that each pin of the kernel targets still answers:
# each *_URL of a pin file (an HTTP HEAD that follows redirects, else a GET
# of one byte), and each commit (a fetch of the commit object alone). The SHA-256 of each file is
# checked when a build fetches it (kernels/lib.sh fetch). Then each file and
# commit of the unkernel build (kernels/unkernel/sources.list). A file that is
# gone is no fault when podos keeps a copy (kernels/kept.list) that answers. A
# line "one source only" names a file with no copy: when a third party deletes
# it, the build stops.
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
	# A store can refuse a request for a short time (sourceware.org did, with
	# a code that curl does not retry): try the whole probe three times.
	for try in 1 2 3; do
		code=$(curl -qsS -o /dev/null -w '%{http_code}' -I -L --retry 3 --max-time 60 "$1") || code=000
		[ "$code" = 200 ] && return 0
		# Some stores sign a redirect for GET only (the assets of a release on
		# objects.githubusercontent.com refuse HEAD with 401): get one byte.
		code=$(curl -qsS -o /dev/null -w '%{http_code}' -r 0-0 -L --retry 3 --max-time 60 "$1") || code=000
		{ [ "$code" = 200 ] || [ "$code" = 206 ]; } && return 0
		[ "$try" = 3 ] || sleep $((try * 10))
	done
	return 1
}

# url_ok URL: head_ok, but a GitHub archive of a tag or a commit is checked
# with git (a hosted session gets HTTP 403 for archive URLs; the archive
# exists when its tag or commit does).
url_ok() {
	case "$1" in
	https://github.com/*/*/archive/refs/tags/*.tar.gz | https://github.com/*/*/archive/refs/tags/*.zip)
		r=${1%%/archive/*} t=${1#*/archive/refs/tags/} t=${t%.tar.gz} t=${t%.zip}
		[ -n "$(git ls-remote "$r" "refs/tags/$t" 2>/dev/null)" ] ;;
	https://github.com/*/*/archive/*.tar.gz)
		r=${1%%/archive/*} c=${1#*/archive/} c=${c%.tar.gz}
		commit_ok "$r" "$c" ;;
	*) head_ok "$1" ;;
	esac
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

# answers FILE URL KEY [COMMIT]: the source answers, or the copy that podos keeps of
# KEY (a SHA-256 or a commit) does. Names a file that has one source only.
answers() {
	copy=$(awk -v k="$3" 'k != "" && $1 == k { print $2; exit }' kernels/kept.list)
	copy=${copy:+https://github.com/PodUtils/podos/releases/download/$copy}
	if [ -n "${4:-}" ]; then commit_ok "$2" "$4"; else url_ok "$2"; fi && first=1 || first=0
	if [ -n "$copy" ] && ! head_ok "$copy"; then
		echo "check-pins: $1: the copy of $2 does not answer: $copy" >&2
		return 1
	fi
	case "$first:${copy:+copy}" in
	1:copy) echo "pin: $1: $2${4:+ $4}: ok, and podos keeps a copy" ;;
	1:) echo "pin: $1: $2${4:+ $4}: ok, one source only" ;;
	0:copy) echo "pin: $1: $2${4:+ $4}: does not answer, podos keeps a copy" ;;
	*) echo "check-pins: $1: $2${4:+ $4} does not answer, and podos keeps no copy" >&2; return 1 ;;
	esac
}

for f in kernels/toolchain.env kernels/unkernel/pin.env kernels/lkl/pin.env kernels/linux/boot/qemu.env \
	kernels/linux/targets/*.env; do
	# Each file is a plain list of NAME=VALUE lines (and comments).
	urls=$(grep -E '^[A-Z0-9_]+_URL=' "$f" | sed 's/^[A-Z0-9_]*_URL=//')
	kind=$(sed -n 's/^SRC_KIND=//p' "$f")
	for u in $urls; do
		if [ "$kind" = git ] && grep -q "^SRC_URL=$u$" "$f"; then
			c=$(sed -n 's/^SRC_COMMIT=//p' "$f")
			answers "$f" "$u" "$c" "$c" || fail=1
		else
			v=$(grep -F "_URL=$u" "$f" | head -n 1) v=${v%%_URL=*}
			answers "$f" "$u" "$(sed -n "s/^${v}_SHA256=//p" "$f")" || fail=1
		fi
	done
	for p in UNKERNEL LKL; do
		repo=$(sed -n "s/^${p}_REPO=//p" "$f")
		[ -n "$repo" ] || continue
		c=$(sed -n "s/^${p}_COMMIT=//p" "$f")
		answers "$f" "$repo" "$c" "$c" || fail=1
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
# The unkernel build: what its own pin files name, and the files that apt of the
# Debian image asks for.
while read -r key kind _ path url _; do
	case "$key" in '' | '#'*) continue ;; esac
	[ "$path" != tool ] || continue # toolchain.env, above
	if [ "$kind" != "${kind%git}" ]; then
		answers kernels/unkernel/sources.list "$url" "$key" "$key" || fail=1
	else
		answers kernels/unkernel/sources.list "$url" "$key" || fail=1
	fi
done <kernels/unkernel/sources.list
exit "$fail"
