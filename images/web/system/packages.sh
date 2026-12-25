#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Make the package disk of the system checks: an ext4 image (label webpkgs)
# with a local apt repository of the packages that the checks install, and
# their dependencies that the image does not have, from the Debian snapshot
# of the image. So the checks need no network, also in a browser. The
# directory upgrade/ is a second repository: some packages of the image (libc,
# systemd, bash, sudo) with a higher version, a changed conffile and a new
# file, for the check of an upgrade.
#
#   images/web/system/packages.sh ARCH STATUS OUT.ext4
#
# STATUS is /var/lib/dpkg/status of the image, or its root tar
# (root-web.tar of images/build.sh). Needs docker for the build container
# (images/tools/container.sh). Exit codes: 0 done, 1 a step failed, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
export PODOS_WORK="${PODOS_WORK:-$repo/.work/images}"
packages="cron systemd-container podman crun netavark aardvark-dns nftables iptables busybox-static docker.io docker-cli docker-buildx docker-compose"
sources="glibc systemd bash sudo"

case "${1:-}" in
arm64 | amd64) ;;
in-container) ;;
*) echo "usage: $0 arm64|amd64 STATUS OUT.ext4" >&2; exit 64 ;;
esac

if [ "$1" != in-container ]; then
	arch="$1" out="${3:?OUT.ext4}"
	mkdir -p "$PODOS_WORK/$arch"
	case "$2" in
	*.tar) tar -xOf "$2" ./var/lib/dpkg/status ;;
	*) cat "$2" ;;
	esac >"$PODOS_WORK/$arch/webpkgs-status"
	"$repo/images/tools/container.sh" "$arch" "$here/packages.sh" in-container "$arch"
	mv "$PODOS_WORK/out/webpkgs-$arch.ext4" "$out"
	exit
fi

arch="$2" w="$PODOS_WORK/$arch"
. "$repo/images/pin.env"
export SOURCE_DATE_EPOCH
t=$(mktemp -d)
trap 'rm -r "${t:?}"' EXIT
mkdir -p "$t"/{state/lists/partial,cache/archives/partial,disk}
cp "$w/webpkgs-status" "$t/status"
. "$repo/images/tools/mirror.sh"
mirror_start
snap="$PODOS_MIRROR/archive"
printf 'deb [check-valid-until=no signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] %s\n' \
	"$snap/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE main" "$snap/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-updates main" \
	"$snap/debian-security/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-security main" >"$t/sources.list"
apt_get() {
	apt-get -q -o APT::Architecture="$arch" -o APT::Architectures="$arch" -o Acquire::Retries=8 -o APT::Sandbox::User=root \
		-o Dir::State="$t/state" -o Dir::State::status="$t/status" -o Dir::Cache="$t/cache" \
		-o Dir::Etc::sourcelist="$t/sources.list" -o Dir::Etc::sourceparts=/nonexistent "$@"
}
apt_get update >/dev/null
# shellcheck disable=SC2086
apt_get install -y --no-install-recommends --download-only $packages >"$t/log" 2>&1 || { tail -n 20 "$t/log" >&2; exit 1; }
# index DIR: the file Packages of the packages in DIR.
index() {
	local f
	for f in "$1"/*.deb; do
		dpkg-deb -f "$f" | sed '/^$/d'
		printf 'Filename: ./%s\nSize: %s\nSHA256: %s\n\n' "$(basename "$f")" "$(stat -c %s "$f")" "$(sha256sum <"$f" | cut -d' ' -f1)"
	done >"$1/Packages"
}
cp "$t"/cache/archives/*.deb "$t/disk/"
index "$t/disk"

# newer PACKAGE.deb: the same package with the version suffix +web1, and the
# same suffix in each exact dependency on a package of its source.
newer() {
	local d="$t/newer" v c
	rm -rf "${t:?}/newer" && dpkg-deb -R "$1" "$d"
	v=$(dpkg-deb -f "$1" Version)
	sed -i -e "s/^Version: .*/Version: $v+web1/" -e "s/(= ${v//+/\\+})/(= $v+web1)/g" "$d/DEBIAN/control"
	mkdir -p "$d/usr/share/web-upgrade"
	c="usr/share/web-upgrade/$(dpkg-deb -f "$1" Package)"
	echo "$v+web1" >"$d/$c"
	[ ! -f "$d/DEBIAN/md5sums" ] || (cd "$d" && md5sum "$c" >>DEBIAN/md5sums)
	for c in etc/bash.bashrc etc/systemd/logind.conf etc/systemd/journald.conf etc/sudo.conf; do
		[ ! -f "$d/$c" ] || echo "# a line of the new version" >>"$d/$c"
	done
	dpkg-deb -Zzstd -z3 --root-owner-group -b "$d" "$t/disk/upgrade/" >/dev/null
}
mkdir "$t/disk/upgrade" "$t/down"
awk -v want=" $sources " -v RS= '{ p = s = v = ""
	n = split($0, l, "\n"); for (i = 1; i <= n; i++) { split(l[i], w, " ")
		if (w[1] == "Package:") p = w[2]; if (w[1] == "Source:") s = w[2]; if (w[1] == "Version:") v = w[2] }
	if (s == "") s = p
	if (index(want, " " s " ") && $0 ~ /\nStatus: install ok installed/) print p "=" v }' "$t/status" >"$t/installed"
# shellcheck disable=SC2046
(cd "$t/down" && apt_get download $(cat "$t/installed") >"$t/log" 2>&1) || { tail -n 20 "$t/log" >&2; exit 1; }
for f in "$t"/down/*.deb; do newer "$f"; done
index "$t/disk/upgrade"
echo "packages.sh: $(ls "$t/disk"/*.deb | wc -l) packages, $(ls "$t/disk/upgrade"/*.deb | wc -l) newer ones, $(du -sm "$t/disk" | cut -f1) MiB"
mkdir -p "$PODOS_WORK/out"
rm -f "${PODOS_WORK:?}/out/webpkgs-${arch:?}.ext4"
E2FSPROGS_FAKE_TIME="$SOURCE_DATE_EPOCH" mke2fs -q -t ext4 -O ^has_journal -m 0 -L webpkgs -d "$t/disk" "$PODOS_WORK/out/webpkgs-$arch.ext4" "$(($(du -sm "$t/disk" | cut -f1) * 11 / 10 + 8))M"
