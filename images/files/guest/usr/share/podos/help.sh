# shellcheck shell=bash
# SPDX-License-Identifier: 0BSD
# `help` with no word shows the first steps, for a person who is new to Linux.
# With a word it is the command of bash, as before. /etc/bash.bashrc reads this.
help() {
	if [ $# -gt 0 ]; then builtin help "$@"; else cat /usr/share/podos/first-steps; fi
}
