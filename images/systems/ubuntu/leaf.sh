#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The leaf of the Ubuntu image: the general part for systemd, and apt.
#
#   images/systems/ubuntu/leaf.sh ROOT      (images/systems/build.sh calls it)
#
# Exit codes: 0 done, 1 a step failed.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
root=$1
die() { echo "ubuntu: $*" >&2; exit 1; }
in_root() { env -i PATH=/usr/sbin:/usr/bin LC_ALL=C SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }

# files/web is for apt and the packages of Debian, which Ubuntu shares. The maker
# of `guest import` is in it too (check 21).
"$here/../lib/systemd.sh" "$root" "$repo/images/files/web" "$here/files"
rm -f "$root/etc/default/locale"
echo "LANG=$WEB_LOCALE" >"$root/etc/default/locale"
# One .pyc file would start systemd-binfmt at each boot (images/hooks/web.sh).
install -d -m 755 "$root/usr/share/podos"
for f in "$root"/usr/lib/binfmt.d/python3.*.conf; do
	[ ! -e "$f" ] || in_root dpkg-divert --quiet --local --rename --divert "/usr/share/podos/${f##*/}" --add "${f#"$root"}"
done

# The live archive, not the snapshot of the build. The package lists of the
# snapshot stay under the names of the live archive, so that the first
# `apt install` needs no `apt update`.
rm -f "$root/etc/apt/sources.list"
find "$root/etc/apt/sources.list.d" -mindepth 1 -delete
cat >"$root/etc/apt/sources.list.d/ubuntu.sources" <<SOURCES
Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports/
Suites: $UBUNTU_SUITE $UBUNTU_SUITE-updates $UBUNTU_SUITE-security
Components: $UBUNTU_COMPONENTS
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
SOURCES
lists="$root/var/lib/apt/lists"
for f in "$lists"/snapshot.ubuntu.com_ubuntu_*; do
	[ -f "$f" ] || die "no package lists in the image"
	n=$(basename "$f" | sed -E 's/^snapshot\.ubuntu\.com_ubuntu_[0-9TZ]+_/ports.ubuntu.com_ubuntu-ports_/')
	mv "$f" "$lists/$n"
done
find "$lists" -mindepth 1 -maxdepth 1 ! -name 'ports.ubuntu.com_*' ! -name partial -exec rm -r {} +
find "$lists" "$root/etc/apt" "$root/var/lib/dpkg" -newermt "@$SOURCE_DATE_EPOCH" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
in_root apt-cache -o Dir::Cache::pkgcache= gencaches >/dev/null
rm -f "$root/var/cache/apt/pkgcache.bin"
[ -s "$root/var/cache/apt/srcpkgcache.bin" ] || die "apt made no source cache"
find "$root/var/log/apt" -mindepth 1 -delete
rm -f "$root/var/log/dpkg.log" "$root/var/log/alternatives.log" "$root/var/log/bootstrap.log"
