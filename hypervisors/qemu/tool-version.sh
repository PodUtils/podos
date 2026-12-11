#!/bin/sh
# SPDX-License-Identifier: 0BSD
# qemu-nbd prints "ARGV0 VERSION"; other QEMU tools print "NAME version VERSION".
set -eu
[ "$#" = 2 ] || { echo "usage: tool-version.sh EXECUTABLE VERSION" >&2; exit 64; }
got=$("$1" --version) || { echo "cannot run $1 --version" >&2; exit 1; }
line=$(printf '%s\n' "$got" | head -n 1)
case ${1##*/} in
qemu-nbd) v=${line#"$1 "} ;;
*) v=${line#* version } ;;
esac
[ "${v%% *}" = "$2" ] || { echo "$1: expected $2, got '$line'" >&2; exit 1; }
printf '%s\n' "$line"
