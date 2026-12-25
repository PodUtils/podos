#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# A guest that is full of tmpfs files, with free pages in the lists of its CPUs:
# Linux ends no program for them (T-176, patch 0200, pcpfull-init.c).
#
#   kernels/linux/boot/pcpfull.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel: it needs two CPUs
# or more. Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4" here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$3/pcpfull"
d="$(realpath "$3/pcpfull")"
shift 4
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Werror -o "$d/root/init" "$here/pcpfull-init.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
rc=0
TMPDIR="$d/tmp" timeout -k 10 120 "$image" mem=1G "$@" initrd="$d/init.cpio.gz" con0=fd:0,fd:1 con=null \
	uml_dir="$d/uml" umid=pcpfull panic=-1 </dev/null >"$d/log" 2>&1 || rc=$?
said="$(sed -n 's/.*\(pcpfull: [0-9]* of .*\)/\1/p' "$d/log" | tr -d '\r')"
if [ "$rc" != 0 ] || [[ $said != "pcpfull: 0 of "*"is ended" ]]; then
	grep -a 'pcpfull:\|Killed process\|free_pcp:' "$d/log" | sed -n '1,8p' | cut -c1-200 >&2 || true
	echo "boot check $name: fail: ${said:-pcpfull: exit $rc, no answer}" >&2
	exit 1
fi
echo "boot check $name: $said"
rm -rf "${d:?}"
