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
Files of other projects, for the builds of podos. They are not a release of podos.

A mirror deletes a file when a newer one comes, and a server can go away. podos pins each file by its SHA-256, so this release keeps the files of one set of pins. The files are unchanged.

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
if [ -f "$assets/sources.txt" ]; then
	found=yes
	cat <<N
The files of the build of the unkernel bundle (\`kernels/unkernel/sources.list\`). The first 12 digits of a name are those of the SHA-256 or of the commit. A \`git-*.tar\` is a bare repository with one commit and no history. The kinds \`source\` and \`source-git\` are the source code of busybox, and the recipes and patches of all packages of Alpine at the commit of that busybox package.

* Licence Debian: packages of Debian main, and the lists of its archive. Each licence permits a copy; the text is in the package, in usr/share/doc/NAME/copyright. The sources: https://snapshot.debian.org at the date in the URL.
* Licence Alpine: packages of Alpine main in one archive. The sources and the licence of each: https://gitlab.alpinelinux.org/alpine/aports, branch 3.24-stable.
* xwayland-satellite: https://github.com/Supreeeme/xwayland-satellite, tag v0.8.3. wlandr: https://github.com/pithings/wland, the tag in the URL.

| File | Kind | Licence | Source |
| --- | --- | --- | --- |
N
	awk -F'\t' '{ printf "| `%s` | %s | %s | %s |\n", $1, $2, $3, $4 }' "$assets/sources.txt"
fi
[ -n "$found" ] || { echo "kept-notes.sh: no file in $assets" >&2; exit 1; }
cat <<'N'

The `.txt` beside a tar of packages is the SHA-256 list of its files. Each `.licenses.txt` gives the licence and the home page that the metadata of each package names. The licence of each package applies to its files, not the licence of podos.

`SHA256SUMS` has a keyless cosign signature (`SHA256SUMS.sigstore.json`) and build provenance of `.github/workflows/locks.yml`.
N
