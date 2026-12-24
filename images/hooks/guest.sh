#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The guest side of the contract between the host and a system with systemd
# (web/README.md), for the hook of each image that has it. Nothing here knows
# a distribution: no package manager, no package name.
#
#   images/hooks/guest.sh ROOT files [DIR...]   install files/guest, then each DIR
#   images/hooks/guest.sh ROOT units MASKS      mask the units of the list MASKS,
#                                               and apply the presets of the image
#
# WEB_USER and WEB_UID (web/settings.env) replace @USER@ and @UID@ in the files.
# WEB_PACKAGES names the package tool: apt (default) or pacman.
# The account must be there before `units`. Exit codes: 0 done, 1 a step failed,
# 64 usage.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
root="${1:-}" step="${2:-}"
[ -d "$root" ] && [ -n "$step" ] || { echo "usage: $0 ROOT files [DIR...] | ROOT units MASKS" >&2; exit 64; }
root=$(cd "$root" && pwd -P)
[ "$root" != / ] || { echo "$0: the root of the host is not an image" >&2; exit 64; }
shift 2
die() { echo "guest.sh: $*" >&2; exit 1; }
in_root() { env -i PATH=/usr/sbin:/usr/bin LC_ALL=C SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }

install_tree() {
	local d f m
	(cd "$1" && find . -mindepth 1 -type d | sort) | while read -r d; do
		install -d -m 755 "$root/$d"
	done
	(cd "$1" && find . -type f | sort) | while read -r f; do
		if [ -x "$1/$f" ]; then m=755; else m=644; fi
		case $f in ./etc/sudoers.d/*) m=440 ;; esac
		sed -e "s/@USER@/$WEB_USER/g" -e "s/@UID@/$WEB_UID/g" "$1/$f" | install -m "$m" /dev/stdin "$root/$f"
	done
}

mask() { # mask KIND NAME DIRECTORY: a link to /dev/null in /etc
	[ -e "$root/usr/lib/$3/$2" ] || die "no $1 $2 in the image"
	install -d -m 755 "$root/etc/$3"
	ln -sf /dev/null "$root/etc/$3/$2"
}

case "$step" in
files)
	install_tree "$here/files/guest"
	for tree in "$@"; do install_tree "$tree"; done
	# The package operations: one common part, and a file for the tool.
	d="$here/files/packages"
	sed -e "s/@UID@/$WEB_UID/g" "$d/guest-packages" | install -m 755 /dev/stdin "$root/usr/lib/podos/guest-packages"
	install -m 644 "$d/${WEB_PACKAGES:-apt}.sh" "$root/usr/lib/podos/packages-tool"
	# The first words that a new user sees: one line and the prompt. The text of
	# the distribution at each login goes; /usr/share/podos/first-steps names it.
	legal=/usr/share/doc
	[ ! -e "$root/usr/share/base-files/motd" ] || legal=/usr/share/base-files/motd
	case ${WEB_PACKAGES:-apt} in pacman) get='sudo pacman -S tree' ;; *) get='sudo apt install tree' ;; esac
	sed -i -e "s|@INSTALL@|$get|" -e "s|@FOLDERS@|${WEB_FOLDERS:-PC}|" -e "s|@LEGAL@|$legal|" "$root/usr/share/podos/first-steps"
	: >"$root/etc/motd"
	if [ -d "$root/etc/update-motd.d" ]; then
		(cd "$root" && find etc/update-motd.d -type f) | while read -r f; do
			in_root dpkg-statoverride --update --add root root 0644 "/$f"
		done
	fi
	;;
units)
	grep -v -e '^#' -e '^$' "$1" | while read -r kind name _; do
		case $kind in
		unit) mask unit "$name" systemd/system ;;
		generator) mask generator "$name" systemd/system-generators ;;
		tmpfiles) mask tmpfiles "$name" tmpfiles.d ;;
		*) die "$1: unknown kind $kind" ;;
		esac
	done
	# No line about the last login, and none about sudo.
	in_root install -o "$WEB_UID" -g "$WEB_UID" -m 644 /dev/null "/home/$WEB_USER/.hushlogin"
	# In the file of the user: /etc/bash.bashrc is of the package bash, and an
	# upgrade asks about each edit there.
	printf '\n%s\n%s\n' '# help with no word shows the first steps.' \
		'[ ! -r /usr/share/podos/help.sh ] || . /usr/share/podos/help.sh' >>"$root/home/$WEB_USER/.bashrc"
	# The packages of the image, which `guest remove` leaves alone.
	in_root sh -c '. /usr/lib/podos/packages-tool && tool_keep && tool_list' | LC_ALL=C sort -u >"$root/usr/lib/podos/image-packages"
	[ -s "$root/usr/lib/podos/image-packages" ] || die "the package tool names no package"
	# The units of the image: another one is of the user (guest serve, line j).
	(cd "$root" && ls usr/lib/systemd/system etc/systemd/system) | grep '\.service$' | LC_ALL=C sort -u >"$root/usr/lib/podos/image-units"
	# First what is on, then what is off: Also= of networkd turns other units on.
	for verb in enable disable; do
		cat "$root"/etc/systemd/system-preset/*.preset | sed -n "s/^$verb //p" | while read -r u; do
			in_root systemctl preset "$u" >/dev/null 2>&1 || die "systemctl preset $u failed"
		done
	done
	for f in "$root"/etc/systemd/user-preset/*.preset; do [ ! -e "$f" ] || cat "$f"; done |
		sed -nE 's/^(enable|disable) //p' | sort | while read -r u; do
		in_root systemctl --global preset "$u" >/dev/null 2>&1 || die "systemctl --global preset $u failed"
	done
	;;
*) die "unknown step $step" ;;
esac
