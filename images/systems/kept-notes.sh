#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The notes of a release packages-DATE-SHA for the files of kept.sh in ASSETS.
#
#   images/systems/kept-notes.sh ASSETS
#
# Exit codes: 0 done, 1 no tar, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
assets="${1:-}"
[ -d "$assets" ] || { echo "usage: $0 ASSETS" >&2; exit 64; }
. "$here/alpine/system.env"
. "$here/arch/system.env"
found=
cat <<'N'
Package files of other distributions, for the builds of podos. They are not a release of podos.

The mirrors of these distributions delete a package file when a newer one comes. podos pins each file by its SHA-256, so this release keeps the files of one set of pins. The files are unchanged.

N
for tar in "$assets"/*-packages-*.tar; do
	[ -f "$tar" ] || continue
	found=yes
	n=$(wc -l <"${tar%.tar}.txt") f="${tar##*/}"
	case "$f" in
	arch-*) echo "* \`$f\`: $n files of Arch Linux ARM (aarch64), from $ARCH_MIRROR on $ARCH_DAY. The build recipes: https://gitlab.archlinux.org/archlinux/packaging/packages and https://github.com/archlinuxarm/PKGBUILDs" ;;
	alpine-*) echo "* \`$f\`: $n files of Alpine Linux $ALPINE_VERSION (aarch64, and the static apk for x86_64), from $ALPINE_MIRROR. The build recipes and the sources: https://gitlab.alpinelinux.org/alpine/aports, branch ${ALPINE_MIRROR##*/v}-stable" ;;
	*) echo "kept-notes.sh: unknown system: $f" >&2; exit 1 ;;
	esac
done
[ -n "$found" ] || { echo "kept-notes.sh: no tar in $assets" >&2; exit 1; }
cat <<'N'

Each `.txt` is the SHA-256 list of the files in its tar. Each `.licenses.txt` gives the licence and the home page that the metadata of each package names. The licence of each package applies to its files, not the licence of podos.

`SHA256SUMS` has a keyless cosign signature (`SHA256SUMS.sigstore.json`) and build provenance of `.github/workflows/locks.yml`.
N
