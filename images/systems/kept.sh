#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The package files of a system whose mirror drops old versions (Arch Linux ARM,
# Alpine). A release packages-DATE-SHA of podos keeps the files of the locks in one
# tar, and SYSTEM/kept.env has its URL and SHA-256. So a pin does not go away with
# the mirror. locks.yml makes that release, only when the locks change.
#
#   images/systems/kept.sh get SYSTEM           before a build: the files of the tar go
#                                               to $PODOS_DL
#   images/systems/kept.sh put SYSTEM OUT       write OUT/SYSTEM-packages-ID.tar with each
#                                               file of the locks, its SHA-256 list (.txt),
#                                               the licence of each package (.licenses.txt),
#                                               and SYSTEM/kept.env and OUT/tag for the release packages-SYSTEM-ID
#   images/systems/kept.sh check SYSTEM         kept.env belongs to the locks (no network)
#
# ID is a hash of the names and checksums. `get` asks the release first. When it does
# not answer, the build asks the mirror. A wrong SHA-256 is always a fault.
# Variables: PODOS_WORK, PODOS_DL, KEPT_BASE (the URL of the releases, for
# kept-test.sh). Exit codes: 0 done, 1 a file is missing or a check failed, 2 a
# checksum is wrong, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
mode="${1:-}" system="${2:-}" out="${3:-}" tag="${4:-}"
case "$mode:$system:${out:+out}:${tag:+tag}" in
get:arch:: | get:alpine:: | check:arch:: | check:alpine:: | put:arch:out:tag | put:alpine:out:tag) ;;
*) echo "usage: $0 get|check arch|alpine | put arch|alpine OUT" >&2; exit 64 ;;
esac
work="${PODOS_WORK:-$repo/.work/images}"
export PODOS_DL="${PODOS_DL:-$work/dl}"
. "$repo/kernels/lib.sh"
. "$here/$system/system.env"
pin="$here/$system/kept.env"
PACKAGES_URL='' PACKAGES_SHA256=''
[ ! -f "$pin" ] || . "$pin"

# files: "SHA-256 NAME URL" of each file once. NAME is its place in $PODOS_DL. The
# static apk has one file name for both build machines, so each has a directory.
files() {
	local mirror="${ARCH_MIRROR:-${ALPINE_MIRROR:-}}"
	{
		# A line of the lock of Arch also has the size.
		awk -v m="$mirror" '{ n = $NF; sub(/.*\//, "", n); print $1, n, m "/" $NF }' \
			"$here/$system/packages.lock" "$here/$system/features.lock"
		[ "$system" != alpine ] || printf '%s %s %s\n' \
			"$APK_SHA256_AMD64" "amd64/${APK_URL_AMD64##*/}" "$APK_URL_AMD64" \
			"$APK_SHA256_ARM64" "arm64/${APK_URL_ARM64##*/}" "$APK_URL_ARM64"
	} | LC_ALL=C sort -u
}
name="$system-packages-$(files | cut -d' ' -f1,2 | sha256sum | cut -c1-12).tar"
id="${name##*-}" id="${id%.tar}" tag="packages-$system-${id}"
fits() { [ "${PACKAGES_URL##*/}" = "$name" ] && [[ $PACKAGES_SHA256 =~ ^[0-9a-f]{64}$ ]]; }

if [ "$mode" = check ]; then
	{ fits && [[ $PACKAGES_URL = */"$tag"/* ]]; } || die "$system: kept.env does not belong to the locks: no release keeps $name (locks.yml makes it)"
	exit 0
fi
mkdir -p "$PODOS_DL"
t=$(mktemp -d "$PODOS_DL/kept.XXXXXX")
trap 'rm -r "${t:?}"' EXIT
mkdir "$t/files"

if [ "$mode" = get ]; then
	if ! fits; then
		log "no release keeps $name: the files come from the mirror"
		exit 0
	fi
	rc=0
	tar=$(PODOS_DL="$t" fetch "$PACKAGES_URL" "$PACKAGES_SHA256") || rc=$?
	[ "$rc" != 2 ] || exit 2
	if [ "$rc" != 0 ]; then
		log "$PACKAGES_URL does not answer: the files come from the mirror"
		exit 0
	fi
	tar -xf "$tar" --no-same-owner --no-same-permissions -C "$t/files"
	n=0
	while read -r sum f _; do
		[ -f "$t/files/$f" ] && [ ! -L "$t/files/$f" ] || die "$name has no $f"
		echo "$sum  $t/files/$f" | sha256sum -c --quiet - >/dev/null 2>&1 || die "$f in $name has another SHA-256" 2
		mkdir -p "$PODOS_DL/$(dirname "$f")"
		mv "$t/files/$f" "$PODOS_DL/$f"
		n=$((n + 1))
	done < <(files)
	log "$n files of $name"
	exit 0
fi

while read -r sum f url; do
	d=$(dirname "$f")
	mkdir -p "$t/files/$d"
	got=$(PODOS_DL="$PODOS_DL/$d" fetch "$url" "$sum")
	cp "$got" "$t/files/$f"
done < <(files)
mkdir -p "$out"
(cd "$t/files" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) >"$t/list"
tar --format=ustar --mtime=@0 --owner=0 --group=0 --numeric-owner --mode=644 \
	-C "$t/files" --verbatim-files-from -T "$t/list" -cf "$out/$name"
size=$(stat -c %s "$out/$name")
# GitHub refuses an asset of 2 GiB.
[ "$size" -lt 2147483648 ] || die "$name has $size bytes: a release takes less than 2 GiB for one file"
(cd "$t/files" && while read -r f; do sha256sum -- "$f"; done <"$t/list") >"$out/${name%.tar}.txt"
# Both kinds of package have a .PKGINFO with "key = value".
while read -r f; do
	info=$(tar -xOf "$t/files/$f" --occurrence=1 .PKGINFO 2>/dev/null) || [ -n "$info" ] || die "$f has no .PKGINFO"
	awk -v f="$f" '
		{ k = $1; v = $0; sub(/^[^=]*= ?/, "", v) }
		k == "license" { l = l (l == "" ? "" : ", ") v }
		k == "url" { u = v }
		END { print f "\t" (l == "" ? "not named" : l) "\t" u }' <<<"$info"
done <"$t/list" >"$out/${name%.tar}.licenses.txt"
echo "$tag" >"$out/tag"
sum=$(sha256sum <"$out/$name" | cut -c1-64)
cat >"$pin" <<P
# SPDX-License-Identifier: 0BSD
# The release that keeps the files of the locks. images/systems/kept.sh writes this file.
PACKAGES_URL=${KEPT_BASE:-https://github.com/PodUtils/podos/releases}/download/$tag/$name
PACKAGES_SHA256=$sum
P
log "$name: $((size >> 20)) MiB, $(wc -l <"$t/list") files"
