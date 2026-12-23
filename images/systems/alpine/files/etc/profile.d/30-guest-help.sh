# shellcheck shell=sh
# SPDX-License-Identifier: 0BSD
# `help` for a login, and for each shell that it starts.
. /usr/share/podos/help.sh
[ -n "${ENV-}" ] || export ENV=/usr/share/podos/help.sh
