#!/bin/bash
# SPDX-License-Identifier: 0BSD
# One feature in a root, with the package manager of the system: the part of
# features.sh that runs in the build container.
#
#   images/systems/features-in.sh SYSTEM BELOW.tar FEATURE_DIR OUT.tar
#
# The packages come from the snapshot that the system was built from, or from
# the files of SYSTEM/features.lock, so the image and its features fit together.
# Exit codes: 0 done, 1 a step failed.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
system=$1 below=$2 feature=$3 out=$4
. "$repo/kernels/lib.sh"
. "$repo/images/pin.env"
# shellcheck source=images/systems/alpine/system.env
[ ! -f "$here/$system/system.env" ] || . "$here/$system/system.env"
export SOURCE_DATE_EPOCH
t=$(mktemp -d)
root="$t/root" log="$out.log"
mkdir "$root"
tar -xpf "$below" --numeric-owner --xattrs --xattrs-include='*' -C "$root"
mount -t proc proc "$root/proc"
mount --rbind /dev "$root/dev"
in_root() { env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }
[ -f "$feature/packages.$system" ] || die "no $feature/packages.$system"
mapfile -t packages < <(grep -v -e '^#' -e '^$' "$feature/packages.$system")

# apt_install: `packages` with apt and the sources in /tmp/sources of the root.
# A list, a cache and a resolver of their own: the image keeps its own.
apt_install() {
	local apt=(apt-get -q -y -o Acquire::Retries=8 -o APT::Sandbox::User=root -o Dir::Etc::sourcelist=/tmp/sources -o Dir::Etc::sourceparts=/nonexistent
		-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold
		-o Dir::State::lists=/tmp/apt/lists -o Dir::Cache=/tmp/apt/cache -o Dpkg::Use-Pty=0)
	mkdir -p "$root/tmp/apt/lists/partial" "$root/tmp/apt/cache/archives/partial"
	printf '#!/bin/sh\nexit 101\n' >"$root/usr/sbin/policy-rc.d"
	chmod 755 "$root/usr/sbin/policy-rc.d"
	local sum url deb pkg i
	if [ -f "$feature/debs.$system" ]; then
		while read -r sum url; do
			deb=$(fetch "$url" "$sum") || return 1
			cp "$deb" "$root/tmp/" || return 1
			pkg=$(dpkg-deb -f "$deb" Package) || return 1
			for i in "${!packages[@]}"; do
				[ "${packages[i]}" != "$pkg" ] || packages[i]="/tmp/${deb##*/}"
			done
		done <"$feature/debs.$system"
	fi
	in_root "${apt[@]}" update && in_root "${apt[@]}" install --no-install-recommends "${packages[@]}" || return 1
	rm "$root/usr/sbin/policy-rc.d"
	find "$root/var/log/apt" -mindepth 1 -delete
	rm -f "$root/var/log/dpkg.log" "$root/var/log/alternatives.log" "$root/var/cache/apt/pkgcache.bin" "$root"/var/lib/dpkg/*-old "$root"/var/cache/debconf/*-old
	[ -z "$(in_root dpkg --audit)" ]
}
# locked: the files of features.lock in /tmp/repo of the root.
locked() {
	local sum path
	mkdir -p "$root/tmp/repo/aarch64"
	while read -r sum path; do cp "$(fetch "$1/${path##* }" "$sum")" "$root/tmp/repo/aarch64/"; done <"$here/$system/features.lock"
}
pacman_install() {
	locked "$ARCH_MIRROR"
	in_root sh -c 'cd /tmp/repo/aarch64 && repo-add -q web.db.tar.gz *.pkg.tar.*' || return 1
	{ sed -e '/^\[core\]/,$d' -E -e 's/^(CheckSpace|DownloadUser)/#&/' "$root/etc/pacman.conf"
		printf '[web]\nSigLevel = Optional TrustAll\nServer = file:///tmp/repo/aarch64\n'; } >"$root/tmp/pacman.conf"
	in_root pacman -Sy --config /tmp/pacman.conf --cachedir /tmp/repo --noconfirm --needed "${packages[@]}" || return 1
	rm -rf "$root/var/lib/pacman/sync" "$root/var/log/pacman.log"
	mkdir -p "$root/var/lib/pacman/sync"
	sed -i "/^%INSTALLDATE%\$/{n;s/.*/$SOURCE_DATE_EPOCH/}" "$root"/var/lib/pacman/local/*/desc
	in_root pacman -Dk
}
apk_install() {
	locked "$ALPINE_MIRROR"
	in_root sh -c 'cd /tmp/repo/aarch64 && apk index -q --allow-untrusted --rewrite-arch aarch64 -o APKINDEX.tar.gz *.apk' || return 1
	in_root apk add --allow-untrusted --no-network --no-cache --repositories-file /dev/null --repository /tmp/repo "${packages[@]}" || return 1
	rm -f "$root/var/log/apk.log"
}

. "$repo/images/tools/mirror.sh"
case $system in
debian)
	mirror_start
	s="$PODOS_MIRROR/archive" k=/usr/share/keyrings/debian-archive-keyring.gpg
	parts=$(. "$repo/images/web/settings.env" && echo "$WEB_COMPONENTS")
	printf "deb [check-valid-until=no signed-by=$k] %s\n" "$s/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE $parts" \
		"$s/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-updates $parts" "$s/debian-security/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-security $parts" >"$root/tmp/sources"
	;;
ubuntu)
	mirror_start
	for s in "$UBUNTU_SUITE" "$UBUNTU_SUITE-updates" "$UBUNTU_SUITE-security"; do
		echo "deb [check-valid-until=no signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] $PODOS_MIRROR/ubuntu/$UBUNTU_SNAPSHOT $s $UBUNTU_COMPONENTS"
	done >"$root/tmp/sources"
	;;
arch) install=pacman_install ;;
alpine) install=apk_install ;;
*) die "no way to install a feature on $system yet" ;;
esac
mv "$root/etc/resolv.conf" "$t/resolv.conf"
cp /etc/resolv.conf "$root/etc/resolv.conf"
"${install:-apt_install}" >"$log" 2>&1 ||
	{ tail -n 30 "$log" >&2; die "the packages of ${feature##*/} are not in (log: $log)"; }
rm "$root/etc/resolv.conf"
mv "$t/resolv.conf" "$root/etc/resolv.conf"
find "$root/tmp" -mindepth 1 -delete

if [ -d "$feature/files" ]; then
	(cd "$feature/files" && find . -type f | LC_ALL=C sort) | while read -r f; do
		install -D -m "$([ -x "$feature/files/$f" ] && echo 755 || echo 644)" "$feature/files/$f" "$root/$f"
	done
fi
if [ -f "$feature/hook.sh" ]; then
	SYSTEM="$system" bash "$feature/hook.sh" "$root" >>"$log" 2>&1 || { tail -n 30 "$log" >&2; die "the hook of ${feature##*/} failed"; }
fi

# A setup file needs only the packages added after the machine was made.
in_root sh -ec '. /usr/lib/podos/packages-tool; tool_list' >"$t/packages"
LC_ALL=C sort -u "$t/packages" >"$root/usr/lib/podos/selection-packages"
[ -s "$root/usr/lib/podos/selection-packages" ] || die "the selection has no packages"

# No state of the build.
find "$root/run" "$root/tmp" -mindepth 1 -delete
rm -f "$root/var/cache/ldconfig/aux-cache"
(cd "$root/etc" && rm -f passwd- group- shadow- gshadow- subuid- subgid-)
umount "$root/proc"
umount -R "$root/dev" 2>/dev/null || umount -l "$root/dev"
tar --sort=name --format=posix --mtime="@$SOURCE_DATE_EPOCH" --clamp-mtime --numeric-owner --xattrs --xattrs-include='*' \
	--pax-option='exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime' -C "$root" -cf "$out.new" .
mv "$out.new" "$out"
rm -r "${t:?}"
