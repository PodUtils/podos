#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Make the package disk of the system checks: an ext4 image (label webpkgs)
# with a local apt repository of the packages that the checks install, and
# their dependencies that the image does not have, from the Debian snapshot
# of the image. So the checks need no network, also in a browser.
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
packages="cron systemd-container podman crun"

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
snap=https://snapshot.debian.org/archive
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
for f in "$t"/cache/archives/*.deb; do
	n=$(basename "$f")
	cp "$f" "$t/disk/$n"
	dpkg-deb -f "$f" | sed '/^$/d'
	printf 'Filename: ./%s\nSize: %s\nSHA256: %s\n\n' "$n" "$(stat -c %s "$f")" "$(sha256sum <"$f" | cut -d' ' -f1)"
done >"$t/disk/Packages"
echo "packages.sh: $(ls "$t/disk"/*.deb | wc -l) packages, $(du -sm "$t/disk" | cut -f1) MiB"
mkdir -p "$PODOS_WORK/out"
rm -f "${PODOS_WORK:?}/out/webpkgs-${arch:?}.ext4"
E2FSPROGS_FAKE_TIME="$SOURCE_DATE_EPOCH" mke2fs -q -t ext4 -O ^has_journal -m 0 -L webpkgs -d "$t/disk" "$PODOS_WORK/out/webpkgs-$arch.ext4" "$(($(du -sm "$t/disk" | cut -f1) * 11 / 10 + 8))M"
