# shellcheck shell=sh
# SPDX-License-Identifier: 0BSD
# `help` with no word shows the first steps, for a person who is new to Linux,
# and `help NAME` what the program NAME says about itself. The one of the shell
# only lists its commands. /etc/profile.d and $ENV read this.
help() {
	if [ $# -eq 0 ]; then
		cat /usr/share/podos/first-steps
	elif busybox --list | grep -qxF -- "$1"; then
		busybox "$1" --help 2>&1
	elif command -v -- "$1" >/dev/null; then
		"$1" --help 2>&1
	else
		echo "There is no program $1." >&2
		return 1
	fi
}
