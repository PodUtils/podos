#!/bin/bash
# SPDX-License-Identifier: 0BSD
# One feature in a root, with the package manager of the system: the part of
# features.sh that runs in the build container.
#
#   images/systems/features-in.sh SYSTEM BELOW.tar FEATURE_DIR OUT.tar
#
# The packages come from the snapshot that the system was built from, so the
# image and its features fit together. Exit codes: 0 done, 1 a step failed.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
system=$1 below=$2 feature=$3 out=$4
. "$repo/kernels/lib.sh"
. "$repo/images/pin.env"
[ ! -f "$here/$system/system.env" ] || . "$here/$system/system.env"
export SOURCE_DATE_EPOCH
t=$(mktemp -d)
root="$t/root" log="$out.log"
mkdir "$root"
tar -xpf "$below" --numeric-owner --xattrs --xattrs-include='*' -C "$root"
mount -t proc proc "$root/proc"
mount --rbind /dev "$root/dev"
in_root() { env -i PATH=/usr/sbin:/usr/bin HOME=/root LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }
mapfile -t packages < <(grep -v -e '^#' -e '^$' "$feature/packages.$system")

case $system in
debian)
	s="https://snapshot.debian.org/archive" k=/usr/share/keyrings/debian-archive-keyring.gpg
	printf "deb [check-valid-until=no signed-by=$k] %s\n" "$s/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE main" \
		"$s/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-updates main" "$s/debian-security/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-security main" >"$root/tmp/sources"
	;;
ubuntu)
	for s in "$UBUNTU_SUITE" "$UBUNTU_SUITE-updates" "$UBUNTU_SUITE-security"; do
		echo "deb [check-valid-until=no signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] https://snapshot.ubuntu.com/ubuntu/$UBUNTU_SNAPSHOT $s $UBUNTU_COMPONENTS"
	done >"$root/tmp/sources"
	;;
*) die "no way to install a feature on $system yet" ;;
esac
# A list, a cache and a resolver of their own: the image keeps its own.
mkdir -p "$root/tmp/apt/lists/partial" "$root/tmp/apt/cache/archives/partial"
mv "$root/etc/resolv.conf" "$t/resolv.conf"
cp /etc/resolv.conf "$root/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' >"$root/usr/sbin/policy-rc.d"
chmod 755 "$root/usr/sbin/policy-rc.d"
apt=(apt-get -q -y -o Acquire::Retries=8 -o APT::Sandbox::User=root -o Dir::Etc::sourcelist=/tmp/sources -o Dir::Etc::sourceparts=/nonexistent
	-o Dir::State::lists=/tmp/apt/lists -o Dir::Cache=/tmp/apt/cache -o Dpkg::Use-Pty=0)
{ in_root "${apt[@]}" update && in_root "${apt[@]}" install --no-install-recommends "${packages[@]}"; } >"$log" 2>&1 ||
	{ tail -n 30 "$log" >&2; die "the packages of ${feature##*/} are not in (log: $log)"; }
rm "$root/usr/sbin/policy-rc.d" "$root/etc/resolv.conf"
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

# No state of the build, and the caches of apt for the new status.
find "$root/var/log/apt" "$root/run" "$root/tmp" -mindepth 1 -delete
rm -f "$root/var/log/dpkg.log" "$root/var/log/alternatives.log" "$root/var/cache/ldconfig/aux-cache" "$root/var/cache/apt/pkgcache.bin" \
	"$root"/var/lib/dpkg/*-old "$root"/var/cache/debconf/*-old
(cd "$root/etc" && rm -f passwd- group- shadow- gshadow- subuid- subgid-)
[ -z "$(in_root dpkg --audit)" ] || die "dpkg --audit has something to say"
umount "$root/proc"
umount -R "$root/dev" 2>/dev/null || umount -l "$root/dev"
tar --sort=name --format=posix --mtime="@$SOURCE_DATE_EPOCH" --clamp-mtime --numeric-owner --xattrs --xattrs-include='*' \
	--pax-option='exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime' -C "$root" -cf "$out.new" .
mv "$out.new" "$out"
rm -r "${t:?}"
