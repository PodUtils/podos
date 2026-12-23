#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The step `web` of hooks/customize.sh, after the step `base`: the leaf of
# the image web (images/web/README.md) in the root directory of the image.
#
#   images/hooks/web.sh ROOT
#
# Each step is deterministic: no time stamps, no random data, no keys. The
# programs of the image run in a chroot. Exit codes: 0 done, 1 a step
# failed, 64 usage.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
root="${1:-}"
[ -d "$root" ] || { echo "usage: $0 ROOT" >&2; exit 64; }
root=$(cd "$root" && pwd -P)
[ "$root" != / ] || { echo "$0: the root of the host is not an image" >&2; exit 64; }
die() { echo "web: $*" >&2; exit 1; }
in_root() { env -i PATH=/usr/sbin:/usr/bin LC_ALL=C SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }
# The name of the user of the page: the files of files/web/ say @USER@. A host
# reads it from the descriptor of the image (web/README.md).
user=user
list() { grep -v -e '^#' -e '^$' "$1" || true; }
# empty DIR: remove what a directory of the image holds.
empty() { find "${root:?}/$1" -mindepth 1 -delete; }

# --- packages ------------------------------------------------------------
# shellcheck disable=SC2046
in_root dpkg --purge $(list "$here/web/drop.list") >/dev/null

# --- files ---------------------------------------------------------------
(cd "$here/files/web" && find . -mindepth 1 -type d | sort) | while read -r d; do
	install -d -m 755 "$root/$d"
done
(cd "$here/files/web" && find . -type f | sort) | while read -r f; do
	if [ -x "$here/files/web/$f" ]; then m=755; else m=644; fi
	install -m "$m" "$here/files/web/$f" "$root/$f"
done
(cd "$here/files/web" && grep -rl '@USER@' .) | while read -r f; do sed -i "s/@USER@/$user/g" "$root/$f"; done
chmod 440 "$root/etc/sudoers.d/web-user"
in_root visudo -cq || die "the sudoers files are not valid"
echo web >"$root/etc/podos-image"
echo 'LANG=C.UTF-8' >"$root/etc/default/locale"

# --- the user of the page ------------------------------------------------
install -d -m 755 "$root/usr/share/podos"
in_root useradd --create-home --uid 1000 --user-group --shell /bin/bash \
	--groups adm,audio,dialout,input,plugdev,render,sudo,systemd-journal,users,video "$user"
(cd "$root/etc" && rm -f passwd- group- shadow- gshadow- subuid- subgid-)

# --- units ---------------------------------------------------------------
install -d -m 755 "$root/etc/systemd/system-generators" "$root/etc/tmpfiles.d"
list "$here/web/masks.list" | while read -r kind unit _; do
	case $kind in
	unit)
		[ -e "$root/usr/lib/systemd/system/$unit" ] || die "masks.list: no unit $unit"
		ln -sf /dev/null "$root/etc/systemd/system/$unit"
		;;
	generator)
		[ -e "$root/usr/lib/systemd/system-generators/$unit" ] || die "masks.list: no generator $unit"
		ln -sf /dev/null "$root/etc/systemd/system-generators/$unit"
		;;
	tmpfiles)
		[ -e "$root/usr/lib/tmpfiles.d/$unit" ] || die "masks.list: no tmpfiles.d file $unit"
		ln -sf /dev/null "$root/etc/tmpfiles.d/$unit"
		;;
	*) die "masks.list: unknown kind $kind" ;;
	esac
done
# First what is on, then what is off: Also= of networkd turns other units on.
for verb in enable disable; do
	sed -n "s/^$verb //p" "$root/etc/systemd/system-preset/10-web.preset" | while read -r u; do
		in_root systemctl preset "$u" >/dev/null 2>&1 || die "systemctl preset $u failed"
	done
done
sed -nE 's/^(enable|disable) //p' "$root/etc/systemd/user-preset/10-web.preset" | sort | while read -r u; do
	in_root systemctl --global preset "$u" >/dev/null 2>&1 || die "systemctl --global preset $u failed"
done
# Python registers .pyc files with binfmt_misc, and for that one file each
# boot runs systemd-binfmt. A package that adds a format (qemu-user-binfmt)
# still makes the service run.
for f in "$root"/usr/lib/binfmt.d/python3.*.conf; do
	[ ! -e "$f" ] || in_root dpkg-divert --quiet --local --rename --divert "/usr/share/podos/${f##*/}" --add "${f#"$root"}"
done
# resolved serves /etc/resolv.conf (the base hook wrote a comment there).
ln -sf ../run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"
# The package keeps a copy of the file that it found: that of the build host.
rm -f "$root/etc/.resolv.conf.systemd-resolved.bak"
grep -Eq '^hosts:.*resolve' "$root/etc/nsswitch.conf" || die "nsswitch.conf does not use resolved"

# --- caches that a first boot would make ----------------------------------
in_root systemd-sysusers
in_root ldconfig
in_root systemd-hwdb update --usr
in_root journalctl --update-catalog
install -d -m 2755 -g "$(awk -F: '$1 == "systemd-journal" { print $3 }' "$root/etc/group")" "$root/var/log/journal"

# --- apt -----------------------------------------------------------------
# The live archive, not the snapshot of the build: a user installs today's
# packages and gets security updates. The package lists of the snapshot stay
# under the names that apt gives the live archive, so that the first
# `apt install` needs no `apt update`.
rm -f "$root/etc/apt/sources.list"
empty etc/apt/sources.list.d
cat >"$root/etc/apt/sources.list.d/debian.sources" <<'SOURCES'
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://deb.debian.org/debian-security
Suites: trixie-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
SOURCES
lists="$root/var/lib/apt/lists"
for f in "$lists"/snapshot.debian.org_archive_debian*; do
	[ -f "$f" ] || die "no package lists in the image"
	n=$(basename "$f" | sed -E 's/^snapshot\.debian\.org_archive_(debian(-security)?)_[0-9TZ]+_/deb.debian.org_\1_/')
	mv "$f" "$lists/$n"
done
find "$lists" -mindepth 1 -maxdepth 1 ! -name 'deb.debian.org_*' ! -name partial -exec rm -r {} +
find "$lists" "$root/etc/apt" "$root/var/lib/dpkg" -newermt "@$SOURCE_DATE_EPOCH" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
# The parsed lists: without them the first apt command takes some 12 s.
in_root apt-cache -o Dir::Cache::pkgcache= gencaches >/dev/null
rm -f "$root/var/cache/apt/pkgcache.bin"
[ -s "$root/var/cache/apt/srcpkgcache.bin" ] || die "apt made no source cache"

# --- state of the build ----------------------------------------------------
: >"$root/etc/machine-id"
empty var/log/journal
empty run
empty tmp
empty var/log/apt
rm -f "$root/var/cache/ldconfig/aux-cache" "$root/var/log/dpkg.log" "$root/var/log/alternatives.log" \
	"$root/var/log/bootstrap.log" "$root/var/lib/systemd/random-seed"
# ConditionNeedsUpdate= compares these with /usr: the caches above are new.
for d in etc var; do
	printf '# This file was created by the build of the image. Its time stamp is that of /usr.\nTIMESTAMP_NSEC=%s000000000\n' \
		"$SOURCE_DATE_EPOCH" >"$root/$d/.updated"
done
