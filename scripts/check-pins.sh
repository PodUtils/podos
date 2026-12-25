#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check over the network that each file and commit that a build downloads can still be
# had (scripts/pins.py names them), that the copy of podos answers (kernels/kept/), and
# that the dated archives and the pinned container images answer. pins.yml runs it each
# week, so that a pin which goes away is known before a release needs it. A source that
# is gone is no fault while podos keeps a copy: the build takes the copy, and the
# last lines name it. The SHA-256 of a file is checked when a build takes it.
#
#   scripts/check-pins.sh
#
# Exit codes: 0 each pin can be had, 1 one cannot, 64 usage.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1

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

# one SET KEY KIND LICENCE PATH URL [REF]: one line for a pin; 1 when no source has it.
one() {
	copy=$(cat kernels/kept/*.list 2>/dev/null | awk -v k="$2" '$1 == k { print $2 } $1 == k { k = "" }')
	copy=${copy:+https://github.com/PodUtils/podos/releases/download/$copy}
	case "$3" in *git) commit_ok "$6" "$2" || tag_ok "$6" "$2" "${7:-}" ;; *) url_ok "$6" ;; esac && first=1 || first=0
	if [ -n "$copy" ] && ! head_ok "$copy"; then
		echo "check-pins: $1: the copy of $6 does not answer: $copy"
		return 1
	fi
	case "$first:${copy:+copy}" in
	1:*) echo "pin: $1: $6: ok${copy:+, and podos keeps a copy}" ;;
	0:copy) echo "gone: $1: $6 does not answer, podos keeps a copy" ;;
	*) echo "check-pins: $1: $6 does not answer, and podos keeps no copy"; return 1 ;;
	esac
}

# tag_ok REPO COMMIT TAG: a server of dumb HTTP cannot fetch by commit.
tag_ok() { [ -n "$3" ] && [ "$(git ls-remote "$1" "$3^{}" "$3" 2>/dev/null | sort -k2 | tail -n 1 | cut -f1)" = "$2" ]; }

# mirror NAME URL...: one of the hosts of a dated archive answers.
mirror() {
	name=$1 n=0
	shift
	for u in "$@"; do
		if head_ok "$u"; then echo "pin: $name: $u: ok"; n=1; else echo "gone: $name: $u does not answer"; fi
	done
	[ "$n" = 1 ] || { echo "check-pins: $name: no host answers"; return 1; }
}

# image REF: the registry has the image of a digest. Its limit for a host is no fault.
image() {
	out=$(skopeo inspect --raw --retry-times 3 "docker://$1" 2>&1) && { echo "pin: image: $1: ok"; return 0; }
	case "$out" in *toomanyrequests*) echo "pin: image: $1: not checked, the limit of the registry"; return 0 ;; esac
	echo "check-pins: image: $1 does not answer"
	return 1
}

case "${1:-}" in
one | mirror | image)
	"$@"
	rc=$?
	echo "done: $1"
	exit "$rc"
	;;
'') ;;
*) echo "usage: $0" >&2; exit 64 ;;
esac
t=$(mktemp -d) || exit 1
trap 'rm -rf "$t"' EXIT
{
	python3 -I scripts/pins.py >"$t/pins" || exit 1
	sed 's/^/one /' "$t/pins"
	. images/pin.env
	for s in debian:"$DEBIAN_SUITE" debian:"$DEBIAN_SUITE-updates" debian-security:"$DEBIAN_SUITE-security"; do
		p="${s%%:*}/$DEBIAN_SNAPSHOT/dists/${s#*:}/InRelease"
		echo "mirror $s https://snapshot.debian.org/archive/$p https://snapshot-cloudflare.debian.org/archive/$p"
	done
	for f in images/systems/ubuntu vm/image; do
		p=$(sed -n 's/^UBUNTU_SNAPSHOT=//p' "$f"/system.env "$f"/pin.env 2>/dev/null)
		s=$(sed -n 's/^UBUNTU_SUITE=//p' "$f"/system.env "$f"/pin.env 2>/dev/null)
		echo "mirror $f https://snapshot.ubuntu.com/ubuntu/$p/dists/$s-updates/InRelease $(sed -n 's/^PACKAGES_URL=//p' "$f/kept.env" 2>/dev/null)"
	done
	for f in arch alpine; do echo "mirror $f $(sed -n 's/^PACKAGES_URL=//p' "images/systems/$f/kept.env")"; done
	if command -v skopeo >/dev/null; then
		{ sed -n 's/^IMAGE=//p' hypervisors/qemu/pin.env; sed -n 's/^FROM /docker.io\/library\//p' images/tools/Dockerfile
			awk '/^IMAGES$/ { exit } /<<.IMAGES/ { on = 1; next } on { print "docker.io/library/" $1 "@sha256:" $3 }' images/web/system/checks/containers/fixtures.sh
		} | sed -E 's/:[^:@/]+@/@/; s/^/image /'
	else
		echo "check-pins: no skopeo: the container images are not checked" >&2
	fi
} | sed "s/ *$//" >"$t/todo" # xargs joins a line that ends with a blank to the next one
[ -s "$t/pins" ] || exit 1
rc=0
xargs -P 8 -L 1 sh "$0" <"$t/todo" >"$t/out" || rc=1
LC_ALL=C sort "$t/out" | grep '^pin: ' || true
LC_ALL=C sort "$t/out" | grep -v -e '^pin: ' -e '^done: ' || true
# Each check came to its end, or this script has a fault.
[ "$(grep -c '^done: ' "$t/out")" = "$(wc -l <"$t/todo")" ] || { echo "check-pins: a check gave no answer" >&2; rc=1; }
exit "$rc"
