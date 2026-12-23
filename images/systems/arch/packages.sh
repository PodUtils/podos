#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The packages of the Arch image as a root tar. images/systems/build.sh runs it
# in the build container with system.env in the environment.
#
#   images/systems/arch/packages.sh OUT.tar
#
# The files of packages.lock are unpacked first, which gives a root that can
# run pacman. Then that pacman installs the same files over it, so that its
# database, the scripts and the hooks of the packages are as on any Arch.
# A package comes from the mirror, or from $PODOS_DL when the mirror has a
# newer one (README.md). Exit codes: 0 done, 1 a step failed, 2 a wrong
# checksum.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
out="$1" work="$(dirname "$1")"
. "$repo/kernels/lib.sh"
t=$(mktemp -d)
root="$t/root" pk="$t/root/var/cache/pacman/pkg"
mkdir -p "$pk"
files=()
while read -r sum _ path; do files+=("$(fetch "$ARCH_MIRROR/$path" "$sum")"); done <"$here/packages.lock"
log "Arch Linux ARM of $ARCH_DAY: ${#files[@]} packages"
# filesystem has the links /bin, /lib and /sbin: it must come first.
for f in "$(printf '%s\n' "${files[@]}" | grep '/filesystem-')" "${files[@]}"; do
	tar -xpf "$f" -C "$root" --numeric-owner --xattrs --xattrs-include='*' --no-overwrite-dir --exclude='.[A-Z]*'
	cp "$f" "$pk/"
done
mount -t proc proc "$root/proc"
mount --rbind /dev "$root/dev"
# The documents of the packages stay out, as in the container image of Arch.
cp "$root/etc/pacman.conf" "$t/pacman.conf"
cat "$here/noextract.conf" >"$t/noextract"
sed -i -e "/^\[options\]/r $t/noextract" "$root/etc/pacman.conf"
sed -E 's/^(CheckSpace|DownloadUser)/#&/' "$root/etc/pacman.conf" >"$root/tmp/pacman.conf"
in_root() { env -i PATH=/usr/sbin:/usr/bin LC_ALL=C.UTF-8 HOME=/root SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }
# What was only unpacked goes first: pacman does not remove a file of
# NoExtract that is there already.
(cd "$root" && rm -rf usr/share/doc usr/share/gtk-doc usr/share/help usr/share/info)
in_root sh -c 'pacman -U --config /tmp/pacman.conf --noconfirm --overwrite "*" /var/cache/pacman/pkg/*.pkg.tar.*' >"$work/packages.log" 2>&1 ||
	{ tail -n 30 "$work/packages.log" >&2; die "pacman failed (log: $work/packages.log)"; }
# Only what the list names is wanted by the user; the rest are dependencies.
in_root pacman -Qq >"$t/all"
# shellcheck disable=SC2046
in_root pacman -D --asdeps $(cat "$t/all") >/dev/null
# shellcheck disable=SC2046
in_root pacman -D --asexplicit $(grep -v -e '^#' -e '^$' "$here/packages.list") >/dev/null
in_root pacman -Dk
in_root pacman -Q >"$work/packages.txt"
umount "$root/proc"
umount -R "$root/dev" 2>/dev/null || umount -l "$root/dev"
find "$root/var/cache/pacman/pkg" "$root/tmp" "$root/run" -mindepth 1 -delete
tar -C "$root" --numeric-owner --xattrs --xattrs-include='*' -cf "$out" .
rm -r "${t:?}"
