#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The copy that podos keeps of the Ubuntu packages of an image. snapshot.ubuntu.com is the
# only server with the packages of a day, and it can fail for an hour. The tar has each
# file that apt asked for in a build, with the signed index, so mirror.py can
# stand in for the server. DIR is images/systems/ubuntu or vm/image, and DIR/kept.env
# names the tar.
#
#   images/tools/kept-debs.sh check DIR           kept.env fits the pins (no network)
#   images/tools/kept-debs.sh put DIR RECORD OUT  the tar of the files in RECORD
#                                                 (PODOS_MIRROR_RECORD), its tag, kept.env
#
# Exit codes: 0 done, 1 no copy or a file whose licence can forbid one, 64 usage.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
mode="${1:-}" name="${2:-}"
case "$mode:$#" in check:2 | put:4) ;; *) echo "usage: $0 check DIR | put DIR RECORD OUT" >&2; exit 64 ;; esac
# shellcheck disable=SC2034 # lib.sh reads it
work="${PODOS_WORK:-$repo/.work/images}"
. "$repo/kernels/lib.sh"
dir="$repo/$name"
case "$name" in
images/systems/ubuntu) set=ubuntu pins="$dir/system.env" ;;
vm/image) set=ubuntu-vm pins="$dir/pin.env" ;;
*) die "no Ubuntu image $name" 64 ;;
esac
id=$({ grep -E '^UBUNTU_(SUITE|SNAPSHOT|COMPONENTS)=' "$pins"; grep -v -e '^#' -e '^$' "$dir/packages.list" | LC_ALL=C sort; } | sha256sum | cut -c1-10)
tag="packages-$set-$id"
if [ "$mode" = check ]; then
	grep -q "/$tag/" "$dir/kept.env" 2>/dev/null || die "$name: no release keeps the packages of these pins (locks.yml, the set $set)"
	exit 0
fi
record="$(cd "$3" && pwd)"
mkdir -p "$4"
out="$(cd "$4" && pwd)"
(cd "$record" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) >"$out/list"
grep -q '\.deb$' "$out/list" || die "$record has no package"
# The licences of these two parts can forbid a copy.
if grep -E '/pool/(restricted|multiverse)/' "$out/list" >&2; then die "no copy of these packages"; fi
tar="$out/$set-debs-$id.tar"
# Each file keeps the time that the server gave: apt puts it into the image.
tar --format=posix --pax-option=delete=atime,delete=ctime --owner=0 --group=0 --numeric-owner --mode=644 \
	-C "$record" --verbatim-files-from -T "$out/list" -cf "$tar"
size=$(stat -c %s "$tar")
[ "$size" -lt 2147483648 ] || die "$tar has $size bytes: a release takes less than 2 GiB for one file"
(cd "$record" && while read -r f; do sha256sum -- "$f"; done <"$out/list") >"${tar%.tar}.txt"
rm "$out/list"
echo "$tag" >"$out/tag"
cat >"$dir/kept.env" <<P
# SPDX-License-Identifier: 0BSD
# The release that keeps the packages of this image. images/tools/kept-debs.sh writes this file.
PACKAGES_URL=https://github.com/PodUtils/podos/releases/download/$tag/${tar##*/}
PACKAGES_SHA256=$(sha256sum <"$tar" | cut -c1-64)
P
log "${tar##*/}: $((size >> 20)) MiB, $(grep -c '\.deb$' "${tar%.tar}.txt") packages"
