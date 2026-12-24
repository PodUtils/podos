#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The package files of a system whose mirror drops old versions (Arch Linux ARM,
# Alpine). Each release of podos keeps the files of the locks in one tar, so
# that a pin does not go away with the mirror.
#
#   images/systems/kept.sh get SYSTEM       before a build: the files that a release
#                                           keeps for these locks go to $PODOS_DL
#   images/systems/kept.sh put SYSTEM OUT   write OUT/SYSTEM-packages-ID.tar with each
#                                           file of the locks, and the SHA-256 list of
#                                           them in OUT/SYSTEM-packages-ID.txt
#
# ID is a hash of the locks. `get` asks the newest release, or KEPT_TAG (for an old
# commit). With no such file it does nothing: the build asks the mirror. Each file
# is checked with the SHA-256 of its lock.
# Variables: PODOS_WORK, PODOS_DL, KEPT_BASE (the URL of the releases, for
# kept-test.sh). Exit codes: 0 done, 1 a file is missing, 2 a checksum is wrong, 64
# usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
mode="${1:-}" system="${2:-}" out="${3:-}"
case "$mode:$system:${out:+out}" in
get:arch: | get:alpine: | put:arch:out | put:alpine:out) ;;
*) echo "usage: $0 get arch|alpine | put arch|alpine OUT" >&2; exit 64 ;;
esac
work="${PODOS_WORK:-$repo/.work/images}"
export PODOS_DL="${PODOS_DL:-$work/dl}"
. "$repo/kernels/lib.sh"
. "$here/$system/system.env"
mirror="$([ "$system" = arch ] && echo "$ARCH_MIRROR" || echo "$ALPINE_MIRROR")"
locks=("$here/$system/packages.lock" "$here/$system/features.lock")
name="$system-packages-$(cat "${locks[@]}" | sha256sum | cut -c1-12).tar"
# SHA-256 and path of each file once. A line of the lock of Arch also has the size.
files() { awk '{ print $1, $NF }' "${locks[@]}" | LC_ALL=C sort -u; }
mkdir -p "$PODOS_DL"
t=$(mktemp -d "$PODOS_DL/kept.XXXXXX")
trap 'rm -r "${t:?}"' EXIT

if [ "$mode" = get ]; then
	base="${KEPT_BASE:-https://github.com/PodUtils/podos/releases}"
	url="$base/latest/download/$name"
	[ -z "${KEPT_TAG:-}" ] || url="$base/download/$KEPT_TAG/$name"
	if ! curl -qfsSL --retry 3 -o "$t/kept.tar" "$url" 2>/dev/null; then
		log "no release keeps $name: the files come from the mirror"
		exit 0
	fi
	mkdir "$t/files"
	tar -xf "$t/kept.tar" --no-same-owner --no-same-permissions -C "$t/files"
	n=0
	while read -r sum path; do
		f="${path##*/}"
		[ -f "$t/files/$f" ] && [ ! -L "$t/files/$f" ] || die "$name has no $f"
		echo "$sum  $t/files/$f" | sha256sum -c --quiet - >/dev/null 2>&1 || die "$f in $name has another SHA-256" 2
		mv "$t/files/$f" "$PODOS_DL/$f"
		n=$((n + 1))
	done < <(files)
	log "$n files of $name"
	exit 0
fi

mkdir "$t/files"
while read -r sum path; do
	f=$(fetch "$mirror/$path" "$sum")
	cp "$f" "$t/files/"
done < <(files)
mkdir -p "$out"
(cd "$t/files" && printf '%s\n' *) | tar --format=ustar --mtime=@0 --owner=0 --group=0 --numeric-owner --mode=644 \
	-C "$t/files" --verbatim-files-from -T - -cf "$out/$name"
# The list of the tar, for a person and for `sha256sum -c`.
(cd "$t/files" && sha256sum -- *) >"$out/${name%.tar}.txt"
log "$name: $(($(stat -c %s "$out/$name") >> 20)) MiB"
