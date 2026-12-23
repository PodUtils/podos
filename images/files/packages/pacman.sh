# shellcheck shell=sh
# SPDX-License-Identifier: 0BSD
# guest-packages with pacman (Arch). Arch does not support a partial update, so
# an installation always brings all packages to the newest version.

# "Packages (3) a-1 b-2 c-3", then "a-1 downloading..." and "installing a...".
pacman_progress() {
	all=1 got=0 put=0
	while read -r a b c _; do
		case "$a $b" in
		"Packages ("*) all=${b#(} all=${all%)} ;;
		*" downloading...") got=$((got + 1)); [ $got -gt $all ] || line $((got * 40 / all)) "$a" ;;
		"installing "* | "upgrading "* | "reinstalling "* | "removing "*)
			put=$((put + 1))
			[ $put -gt $all ] || line $((40 + put * 60 / all)) "${b%...}"
			;;
		esac
	done
}
pac() { run pacman_progress sh -c '{ pacman --noconfirm --noprogressbar --color never "$@"; echo $? >/run/podos/packages.pac; } 2>&1 | tee /dev/fd/3; exit "$(cat /run/podos/packages.pac)"' - "$@"; }
why() {
	if grep -qi 'no space left\|not enough free disk space' $log; then echo full
	elif grep -qi 'target not found' $log; then echo name
	elif grep -qi 'could not resolve\|failed retrieving file\|failed to synchronize\|connection timed out\|could not connect\|failed to connect' $log; then echo network
	else echo exit; fi
}

tool_install() {
	cut=
	# The lock of a pacman that a cut has ended. What it unpacked is there, and
	# its database does not know it yet.
	if [ -e /var/lib/pacman/db.lck ] && ! pidof pacman >/dev/null; then
		rm /var/lib/pacman/db.lck
		cut='--overwrite=*'
	fi
	pac -Syu --needed ${cut:+"$cut"} "$@" || fault install "$(why)" 1
	find /var/cache/pacman/pkg -mindepth 1 -delete
}
tool_versions() { pacman -Q "$@" 2>/dev/null | tr ' ' '='; }
tool_remove() { pac -Rns "$@" || fault remove "$(why)" 1; }
tool_check() { run cat pacman -Dk || fault depends exit $?; }
