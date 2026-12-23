#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The leaf of the Alpine image: the guest program for OpenRC, the user, the
# services and the repositories.
#
#   images/systems/alpine/leaf.sh ROOT      (images/systems/build.sh calls it)
#
# Exit codes: 0 done, 1 a step failed.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$1" && pwd -P)
[ "$root" != / ] || exit 64
die() { echo "alpine: $*" >&2; exit 1; }
in_root() { env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }

(cd "$here/files" && find . -type f | sort) | while read -r f; do
	m=644
	case $f in ./usr/lib/podos/* | ./etc/init.d/*) m=755 ;; ./etc/sudoers.d/*) m=440 ;; esac
	install -D -m 644 /dev/null "$root/$f"
	sed -e "s/@USER@/$WEB_USER/g" -e "s/@UID@/$WEB_UID/g" "$here/files/$f" >"$root/$f"
	chmod $m "$root/$f"
done
d="$here/../../files/packages"
sed -e "s/@UID@/$WEB_UID/g" "$d/guest-packages" >"$root/usr/lib/podos/guest-packages"
chmod 755 "$root/usr/lib/podos/guest-packages"
install -m 644 "$d/apk.sh" "$root/usr/lib/podos/packages-tool"
for d in checkpoint suspend resume identity; do install -d -m 755 "$root/etc/podos/$d.d"; done
in_root visudo -cq || die "the sudoers files are not valid"

# --- the user: no password, and no lock either, so that SSH takes a key -------
in_root adduser -D -u "$WEB_UID" -s /bin/sh "$WEB_USER"
IFS=,
for g in $USER_GROUPS; do in_root addgroup "$WEB_USER" "$g"; done
unset IFS
sed -i "s/^$WEB_USER:!:/$WEB_USER:*:/" "$root/etc/shadow"
# The day of the last password change is the day of the build.
sed -i -E "s/^($WEB_USER:\*:)[0-9]*/\1$((SOURCE_DATE_EPOCH / 86400))/" "$root/etc/shadow"
(cd "$root/etc" && rm -f passwd- group- shadow- gshadow-)

# --- services: those of setup-alpine, without the hardware of a PC --------------
rc() { in_root rc-update -q add "$1" "$2"; }
rc devfs sysinit
rc dmesg sysinit
rc mdevd sysinit
rc mdevd-init sysinit
rc cgroups sysinit
rc sysctl boot
rc guest boot
rc hostname boot
rc bootmisc boot
rc syslog boot
rc networking default
rc killprocs shutdown
rc savecache shutdown
# What the image starts: another service is of the user (guest serve, line j).
(cd "$root/etc/runlevels" && ls sysinit boot default) | grep -v -e ':$' -e '^$' | LC_ALL=C sort -u >"$root/usr/lib/podos/image-services"
# The dependencies of the services, as savecache would store them at the first
# power off: without them the first boot takes 3 s more.
in_root rc-update --update
install -d -m 755 "$root/var/cache/rc"
for f in deptree depconfig; do
	[ -s "$root/run/openrc/$f" ] || die "rc-update made no $f"
	cp "$root/run/openrc/$f" "$root/var/cache/rc/"
done

# --- repositories ---------------------------------------------------------------
# Plain HTTP: apk checks the signature of each index and package, and a TLS
# connection costs CPU that is emulated.
printf '%s\n' "${ALPINE_MIRROR/https/http}/main" "${ALPINE_MIRROR/https/http}/community" >"$root/etc/apk/repositories"

# --- no identity, no state of the build --------------------------------------------
printf '%s\n' "127.0.0.1	localhost" "::1	localhost ip6-localhost ip6-loopback" >"$root/etc/hosts"
echo alpine >"$root/etc/hostname"
: >"$root/etc/machine-id"
: >"$root/etc/resolv.conf"
rm -f "$root"/etc/ssh/ssh_host_* "$root/var/log/apk.log"
for d in run tmp var/tmp var/log var/cache/apk; do [ ! -d "$root/$d" ] || find "$root/$d/" -xdev -mindepth 1 -delete; done
