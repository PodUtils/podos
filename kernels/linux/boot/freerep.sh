#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The host side of the freerep check of a UML guest (check.sh, umlmem.c,
# T-069): read the allocated size of the memory file of the UML process
# after the guest touched MIB MiB and after it freed them.
#
#   kernels/linux/boot/freerep.sh MARKDIR PIDFILE MIB SECS OUT
#
# MARKDIR is the hostfs directory of the guest: the guest writes
# "touched" and "freed", this script writes "go" and "done". PIDFILE
# holds the PID of the UML process (uml_dir=, umid=). The memory file is
# deleted: the script finds the FD of the UML process with the inode of
# the memory file in /proc/PID/maps, and stats it. After "freed" it reads
# the size every 0.2 s until it dropped by 3/4 of MIB MiB or SECS seconds
# passed. OUT gets "touched BYTES" and "freed BYTES MS", or "error TEXT".
# Exit codes: 0 done (OUT has the result), 1 no result, 64 usage.
set -uo pipefail

[ $# -eq 5 ] || { echo "usage: $0 MARKDIR PIDFILE MIB SECS OUT" >&2; exit 64; }
marks="$1" pidfile="$2" mib="$3" secs="$4" out="$5"

# wait_file PATH TENTHS: 0 when PATH is there within TENTHS of a second.
wait_file() {
	local i
	for ((i = 0; i < $2; i++)); do
		[ -e "$1" ] && return 0
		sleep 0.1
	done
	return 1
}

# memfd PID: the /proc/PID/fd/N of the memory file (vm_file-* or, with
# O_TMPFILE, #INODE in the tempdir), matched by its path and its inode.
# The inode alone is not unique: each tmpfs counts its own inodes.
memfd() {
	local ino path f
	read -r ino path < <(awk '$6 ~ /\/(vm_file-|#[0-9]+$|memfd:uml-physmem)/ { print $5, $6; exit }' "/proc/$1/maps" 2>/dev/null)
	[ -n "$path" ] || return 1
	for f in "/proc/$1/fd/"*; do
		case "$(readlink "$f")" in "$path" | "$path (deleted)") ;; *) continue ;; esac
		[ "$(stat -L -c %i "$f" 2>/dev/null)" = "$ino" ] && { echo "$f"; return 0; }
	done
	return 1
}

# used FD: the allocated bytes of the file.
used() {
	stat -L -c '%b %B' "$1" 2>/dev/null | awk '{ print $1 * $2 }'
}

: >"$out"
# The guest touches its memory after the boot and the other checks.
wait_file "$marks/touched" 3000 || { echo "error no mark touched" >"$out"; exit 1; }
pid="$(cat "$pidfile" 2>/dev/null)"
fd="$(memfd "$pid")" || { echo "error no memory file of the UML process ${pid:-?}" >"$out"; : >"$marks/go"; exit 1; }
a="$(used "$fd")"
echo "touched $a" >"$out"
: >"$marks/go"
wait_file "$marks/freed" $((secs * 10)) || { echo "error no mark freed" >>"$out"; exit 1; }
t0="$(date +%s%N)"
want=$((a - mib * 1048576 * 3 / 4))
b="$a"
while :; do
	b="$(used "$fd")"
	[ -n "$b" ] || { echo "error the memory file is gone" >>"$out"; break; }
	ms=$((($(date +%s%N) - t0) / 1000000))
	[ "$b" -le "$want" ] && break
	[ "$ms" -lt $((secs * 1000)) ] || break
	sleep 0.2
done
echo "freed ${b:-0} ${ms:-0}" >>"$out"
: >"$marks/done"
