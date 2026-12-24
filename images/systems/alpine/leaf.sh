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
in_root sh -ec '. /usr/lib/podos/packages-tool; tool_keep; tool_list' >"$root/tmp/image-packages"
LC_ALL=C sort -u "$root/tmp/image-packages" >"$root/usr/lib/podos/image-packages"
[ -s "$root/usr/lib/podos/image-packages" ] || die "apk names no installed packages"
install -D -m 644 "$here/../../files/guest/etc/sysctl.d/99-guest-console.conf" "$root/etc/sysctl.d/99-guest-console.conf"
for d in checkpoint suspend resume identity; do install -d -m 755 "$root/etc/podos/$d.d"; done
in_root visudo -cq || die "the sudoers files are not valid"

# --- the user: no password, and no lock either, so that SSH takes a key -------
in_root adduser -D -u "$WEB_UID" -s /bin/sh "$WEB_USER"
IFS=,
for g in $USER_GROUPS; do in_root addgroup "$WEB_USER" "$g"; done
unset IFS
# The image has one login account. Give its rootless containers a full range.
for file in subuid subgid; do
	touch "$root/etc/$file"
	if ! grep -q "^$WEB_USER:" "$root/etc/$file"; then
		awk -F: '$2 < 165536 && $2+$3 > 100000 { exit 1 }' "$root/etc/$file" || die "overlapping range in $file"
		echo "$WEB_USER:100000:65536" >>"$root/etc/$file"
	fi
done
install -d -m 0700 -o "$WEB_UID" -g "$(in_root id -g "$WEB_USER")" "$root/home/$WEB_USER/.local" "$root/home/$WEB_USER/.local/share"
ln -s /data/lib/user-containers "$root/home/$WEB_USER/.local/share/containers"
for name in containers docker containerd; do ln -s "/data/lib/$name" "$root/var/lib/$name"; done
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

# --- the first words that a new user sees: one line and the prompt ------------------
guest="$here/../../files/guest"
install -m 644 "$guest/etc/profile.d/10-guest-welcome.sh" "$root/etc/profile.d/40-guest-welcome.sh"
sed -e 's|@INSTALL@|sudo apk add tree|' -e "s|@FOLDERS@|$WEB_FOLDERS|" -e 's|@LEGAL@|each package: apk info --license NAME|' \
	-e 's|^  help cd   .*|  help ls                 Explain a command, here "ls".|' "$guest/usr/share/podos/first-steps" >"$root/usr/share/podos/first-steps"
! grep -q '@[A-Z]*@' "$root/usr/share/podos/first-steps" || die "a word of the first steps is not filled in"
: >"$root/etc/motd"
# The kernel has no SYN cookies, and the error about it would be the first line. A
# file of the same name in /etc takes the place of that of the package.
{
	echo "# /usr/lib/sysctl.d/00-alpine.conf without the keys that this kernel does not have."
	grep -v '^net\.ipv4\.tcp_syncookies' "$root/usr/lib/sysctl.d/00-alpine.conf"
} >"$root/etc/sysctl.d/00-alpine.conf"
[ "$(wc -l <"$root/etc/sysctl.d/00-alpine.conf")" = "$(wc -l <"$root/usr/lib/sysctl.d/00-alpine.conf")" ] || die "00-alpine.conf has another form now"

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
