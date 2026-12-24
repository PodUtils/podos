# shellcheck shell=sh disable=SC3013 # -ef: dash, busybox and bash have it
# SPDX-License-Identifier: 0BSD
# One line for the person at the terminal of the page: a login on the console
# of the machine, not SSH and not a terminal of a desktop.
if [ -n "${PS1-}" ] && read -r _tty 2>/dev/null </sys/class/tty/console/active && [ /dev/fd/0 -ef "/dev/${_tty##* }" ]; then
	echo 'Welcome to your Linux. Type help for a few first steps.'
fi
unset _tty
