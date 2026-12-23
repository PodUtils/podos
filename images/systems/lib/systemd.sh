#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The part of a leaf that each system with systemd has: the guest side of the
# contract (images/hooks/guest.sh), the user, networkd and resolved, and a
# root with no identity. The leaf of the system calls it.
#
#   images/systems/lib/systemd.sh ROOT [DIR...]    DIR: more files of the leaf
#
# From the environment: WEB_USER, WEB_UID, WEB_LOCALE, USER_GROUPS,
# SOURCE_DATE_EPOCH. Exit codes: 0 done, 1 a step failed.
set -euo pipefail

repo=$(cd "$(dirname "$0")/../../.." && pwd)
root=$(cd "$1" && pwd -P)
shift
[ "$root" != / ] || { echo "systemd.sh: the root of the host is not an image" >&2; exit 64; }
die() { echo "systemd.sh: $*" >&2; exit 1; }
in_root() { env -i PATH=/usr/sbin:/usr/bin LC_ALL=C SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }
unit() { [ -e "$root/usr/lib/systemd/$1/$2" ] || [ -e "$root/etc/systemd/$1/$2" ]; }

# --- files, user -----------------------------------------------------------
"$repo/images/hooks/guest.sh" "$root" files "$@"
# sudo-rs wants what sudo sets by itself.
chmod 440 "$root/etc/sudoers"
in_root visudo -cq || die "the sudoers files are not valid"
in_root useradd --create-home --uid "$WEB_UID" --user-group --shell /bin/bash --groups "$USER_GROUPS" "$WEB_USER"
(cd "$root/etc" && rm -f passwd- group- shadow- gshadow- subuid- subgid- .pwd.lock)
echo "LANG=$WEB_LOCALE" >"$root/etc/locale.conf"

# --- units -----------------------------------------------------------------
# One list of masks and one of presets for all systems: a line for a unit
# that this system does not have is left out.
masks=$(mktemp)
trap 'rm -f "$masks"' EXIT
grep -v -e '^#' -e '^$' "$repo/images/web/masks.list" | while read -r kind name why; do
	case $kind in
	unit) dir=systemd/system ;;
	generator) dir=systemd/system-generators ;;
	tmpfiles) dir=tmpfiles.d ;;
	*) die "masks.list: unknown kind $kind" ;;
	esac
	if [ -e "$root/usr/lib/$dir/$name" ]; then echo "$kind $name $why"; else echo "no $kind $name here" >&2; fi
done >"$masks"
for kind in system user; do
	for f in "$root/etc/systemd/$kind-preset"/*.preset; do
		[ -e "$f" ] || continue
		while read -r verb name; do
			case $verb in enable | disable) unit $kind "$name" || { echo "no $kind unit $name here" >&2; sed -i "/^$verb $name\$/d" "$f"; } ;; esac
		done < <(cat "$f")
	done
done
"$repo/images/hooks/guest.sh" "$root" units "$masks"

# --- network names -----------------------------------------------------------
printf '%s\n' "127.0.0.1	localhost" "::1	localhost ip6-localhost ip6-loopback" \
	"ff02::1	ip6-allnodes" "ff02::2	ip6-allrouters" >"$root/etc/hosts"
ln -sfn ../run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"
rm -f "$root/etc/.resolv.conf.systemd-resolved.bak"
grep -Eq '^hosts:.*resolve' "$root/etc/nsswitch.conf" || die "nsswitch.conf does not use resolved"
grep -Eq '^hosts:.*myhostname' "$root/etc/nsswitch.conf" || die "nsswitch.conf has no myhostname"

# --- caches that a first boot would make --------------------------------------
in_root systemd-sysusers
in_root ldconfig
in_root systemd-hwdb update --usr
in_root journalctl --update-catalog

# --- no identity, no state of the build ------------------------------------------
rm -f "$root"/etc/ssh/ssh_host_* "$root/var/lib/dbus/machine-id" "$root/var/lib/systemd/random-seed" \
	"$root/var/lib/systemd/credential.secret" "$root/var/cache/ldconfig/aux-cache"
: >"$root/etc/machine-id"
echo podos >"$root/etc/hostname"
for d in run tmp var/tmp var/log/journal; do [ ! -d "$root/$d" ] || find "$root/$d" -xdev -mindepth 1 -delete; done
install -d -m 2755 -g "$(awk -F: '$1 == "systemd-journal" { print $3 }' "$root/etc/group")" "$root/var/log/journal"
# ConditionNeedsUpdate= compares these with /usr: the caches above are new.
for d in etc var; do
	printf '# This file was created by the build of the image. Its time stamp is that of /usr.\nTIMESTAMP_NSEC=%s000000000\n' \
		"$SOURCE_DATE_EPOCH" >"$root/$d/.updated"
done
