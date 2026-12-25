#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The notes of a release packages-SET-ID for the files in ASSETS (kernels/kept.sh,
# images/systems/kept.sh, images/tools/kept-debs.sh).
#
#   images/systems/kept-notes.sh ASSETS
#
# Exit codes: 0 done, 1 no file, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
assets="${1:-}"
[ -d "$assets" ] || { echo "usage: $0 ASSETS" >&2; exit 64; }
. "$here/alpine/system.env"
. "$here/arch/system.env"
found=
cat <<'N'
Files of other projects, for the builds of podos. They are not a release of podos.

A server deletes a file or goes away. podos pins each file by its SHA-256, so this release keeps the files of one set of pins. The files are unchanged.

N
for tar in "$assets"/*-packages-*.tar "$assets"/*-debs-*.tar; do
	[ -f "$tar" ] || continue
	found=yes
	n=$(wc -l <"${tar%.tar}.txt") f="${tar##*/}"
	case "$f" in
	arch-*) echo "* \`$f\`: $n files of Arch Linux ARM (aarch64), from $ARCH_MIRROR on $ARCH_DAY. The build recipes: https://gitlab.archlinux.org/archlinux/packaging/packages and https://github.com/archlinuxarm/PKGBUILDs" ;;
	alpine-*) echo "* \`$f\`: $n files of Alpine Linux $ALPINE_VERSION (aarch64, and the static apk for x86_64), from $ALPINE_MIRROR. The build recipes and the sources: https://gitlab.alpinelinux.org/alpine/aports, branch ${ALPINE_MIRROR##*/v}-stable" ;;
	ubuntu-*) echo "* \`$f\`: $n files of Ubuntu main and universe with their signed index, under their paths at https://snapshot.ubuntu.com. The licence of each package is in it, in usr/share/doc/NAME/copyright. The sources: https://snapshot.ubuntu.com at the same date, and https://launchpad.net/ubuntu/+source/NAME" ;;
	*) echo "kept-notes.sh: unknown set: $f" >&2; exit 1 ;;
	esac
done
if [ -f "$assets/sources.txt" ]; then
	found=yes
	# line WORD TEXT: a line of the notes for a licence word or a file of the set.
	line() { ! grep -qE "$1" "$assets/sources.txt" || echo "* $2"; }
	echo 'The first 12 digits of a name are those of the SHA-256 or of the commit. A `git-*.tar` is a bare repository with one commit and no history.'
	echo
	line $'\tsource' 'The kinds `source` and `source-git` are the source code of busybox, and the recipes and patches of all packages of Alpine at the commit of that busybox package.'
	line $'\tDebian\t' 'Licence Debian: packages of Debian main, and the lists of its archive. Each licence permits a copy; the text is in the package, in usr/share/doc/NAME/copyright. The sources: https://snapshot.debian.org at the date in the URL.'
	line $'\tUbuntu\t' 'Licence Ubuntu: packages of Ubuntu main, with the licence in the package. The sources: https://snapshot.ubuntu.com at the date in the URL.'
	line $'\tAlpine\t' 'Licence Alpine: packages of Alpine main in one archive. The sources and the licence of each: https://gitlab.alpinelinux.org/alpine/aports, the branch of the version in the URL.'
	line $'\tKey\t' 'Licence Key: the public key that signs an archive.'
	line 'xwayland-satellite' 'xwayland-satellite: https://github.com/Supreeeme/xwayland-satellite, tag v0.8.3. wlandr: https://github.com/pithings/wland, the tag in the URL.'
	line 'gvisor' 'gVisor: https://github.com/google/gvisor, the tag in the URL.'
	line 'packages.mozilla.org' 'Firefox: the unaltered package of Mozilla. The source: https://archive.mozilla.org/pub/firefox/releases/. Firefox is a trademark of the Mozilla Foundation.'
	line 'download.docker.com' 'Docker: https://github.com/moby/moby, https://github.com/docker/cli, https://github.com/docker/buildx, https://github.com/docker/compose and https://github.com/containerd/containerd, at the version in each name.'
	line 'pkgs.tailscale.com' 'Tailscale: https://github.com/tailscale/tailscale, at the version in the name.'
	printf '\n| File | Kind | Licence | Source |\n| --- | --- | --- | --- |\n'
	awk -F'\t' '{ printf "| `%s` | %s | %s | %s |\n", $1, $2, $3, $4 }' "$assets/sources.txt"
fi
[ -n "$found" ] || { echo "kept-notes.sh: no file in $assets" >&2; exit 1; }
cat <<'N'

The `.txt` beside a tar of packages is the SHA-256 list of its files. A `.licenses.txt` gives the licence and the home page that the metadata of each package names. The licence of each package applies to its files, not the licence of podos.

`SHA256SUMS` has a keyless cosign signature (`SHA256SUMS.sigstore.json`) and build provenance of `.github/workflows/locks.yml`.
N
