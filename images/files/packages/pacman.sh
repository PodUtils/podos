# shellcheck shell=sh disable=SC2154 # log: guest-packages
# SPDX-License-Identifier: 0BSD
# guest-packages with pacman (Arch). Arch does not support a partial update, so
# an installation always brings all packages to the newest version.

# "Packages (3) a-1 b-2 c-3", then "a-1 downloading..." and "installing a...".
# When all is there already, pacman says "there is nothing to do" and no size.
pacman_progress() {
	all=1 got=0 put=0 download="0 B" space=""
	while read -r a b rest; do
		case "$a $b" in
		"Total Download") download=${rest#Size:} ;;
		"Total Installed" | "Net Upgrade") space=${rest#Size:} ;;
		":: Proceed")
			if [ -n "$space" ]; then
				printf '%s\n' "$download" "$space" | awk '
					BEGIN { u["B"]=1; u["KiB"]=1024; u["MiB"]=1024^2; u["GiB"]=1024^3 }
					$2 in u { printf "%s %.0f B\n", (NR==1 ? "Download size:" : "Space needed:"), ($1>0 ? $1*u[$2] : 0) }' >&2
			fi
			;;
		"there is") printf 'Download size: 0 B\nSpace needed: 0 B\n' >&2 ;;
		"Packages ("*) all=${b#(} all=${all%)} ;;
		*" downloading...") got=$((got + 1)); [ $got -gt $all ] || line $((got * 40 / all)) "$a" ;;
		"installing "* | "upgrading "* | "reinstalling "* | "removing "*)
			put=$((put + 1))
			[ $put -gt $all ] || line $((40 + put * 60 / all)) "${b%...}"
			;;
		esac
	done
}
pac() { run words pacman_progress pacman --noconfirm --noprogressbar --color never "$@"; }
why() {
	if grep -qi 'no space left\|not enough free disk space' "$log"; then echo full
	elif grep -qi 'target not found' "$log"; then echo name
	elif grep -qi 'could not resolve\|failed retrieving file\|failed to synchronize\|connection timed out\|could not connect\|failed to connect' "$log"; then echo network
	else echo exit; fi
}

tool_install() {
	cut=
	# The lock of a pacman that a cut has ended. What it unpacked is there, and
	# its database does not know it yet. Only where packages put their files: a
	# file of the user anywhere else still stops pacman.
	if [ -e /var/lib/pacman/db.lck ] && ! pidof pacman >/dev/null; then
		rm /var/lib/pacman/db.lck
		cut='--overwrite=usr/bin/*,usr/lib/*,usr/share/*,usr/include/*'
	fi
	pac -Syu --needed ${cut:+"$cut"} "$@" || fault install "$(why)" 1
	find /var/cache/pacman/pkg -mindepth 1 -delete
}
# pacman writes its database after the files; an installation again heals a cut.
tool_broken() { return 1; }
tool_room() { usage; }
tool_repair() { :; }
tool_versions() { pacman -Q "$@" 2>/dev/null | tr ' ' '='; }
# Not -n: what the user has edited in /etc stays, as NAME.pacsave.
tool_remove() { pac -Rs "$@" || fault remove "$(why)" 1; }
# For the build of the image: its packages, and none of them goes with another one.
tool_list() { pacman -Qq; }
tool_keep() { tool_list | xargs pacman -D --asexplicit >/dev/null; }
tool_check() { run status cat pacman -Dk || fault depends exit $?; }
tool_manual() { pacman -Qqe; }
