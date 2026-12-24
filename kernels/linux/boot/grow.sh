#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The growth check of the UML targets (patch 0086). The file of the disk gets
# larger while the guest writes to it. The guest takes the new size, grows
# its mounted ext4 and fills it (grow-init.c). One guest asks by sysfs, for
# the next one the host asks by mconsole. A smaller file is refused, and
# e2fsck finds no fault in the disk. The map of ubd.dirty= must grow too.
#
#   kernels/linux/boot/grow.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel.
# Exit codes: 0 pass or skip, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/grow"
d="$(realpath "$3/grow")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)"
PATH="$PATH:/usr/sbin:/sbin"
kernel=""
fail() {
	[ -z "$kernel" ] || kill -KILL "$kernel" 2>/dev/null || true
	grep -a '^grow: ' "$d/log" 2>/dev/null | cut -c1-200 >&2 || true
	echo "boot check $name: fail: growth: $*" >&2
	exit 1
}
if ! command -v mkfs.ext4 >/dev/null || ! command -v e2fsck >/dev/null; then
	echo "boot check $name: growth: skipped: no mkfs.ext4 or e2fsck on the host"
	exit 0
fi
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/root/init" "$here/grow-init.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"

# mconsole COMMAND: ask the running guest, as uml_mconsole does.
mconsole() {
	python3 -I - "$d/uml/grow/mconsole" "$1" <<'P'
import os, socket, struct, sys
path, command = sys.argv[1], sys.argv[2].encode()
s = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
s.settimeout(20)
s.bind(path + ".check")
try:
    s.sendto(struct.pack("III", 0xCAFEBABE, 2, len(command)) + command.ljust(512, b"\0"), path)
    err, _, n = struct.unpack("III", s.recv(4096 + 12)[:12])
finally:
    os.unlink(path + ".check")
sys.exit(1 if err else 0)
P
}
wait_for() { # wait_for TEXT: a line of the guest
	local i
	for i in $(seq 1200); do
		grep -aq "$1" "$d/log" && return 0
		kill -0 "$kernel" 2>/dev/null || return 1
		sleep 0.05
	done
	return 1
}

t0=$SECONDS
for how in rescan mconsole; do
	rm -f "$d/disk" "$d/dirty" && truncate -s 160M "$d/disk"
	mkfs.ext4 -q -F -E lazy_itable_init=0,lazy_journal_init=0 "$d/disk"
	env TMPDIR="$d/tmp" timeout -k 10 180 "$image" mem=256M "ubd0=$d/disk" "ubd.dirty=$d/dirty" "grow=$how" "$@" \
		initrd="$d/init.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid=grow panic=-1 </dev/null >"$d/log" 2>&1 &
	kernel=$!
	wait_for 'grow: ready' || fail "$how: the guest is not ready"
	grep -q ' 160 20 167772160 ' "$d/dirty" || fail "$how: the map at boot: $(cat "$d/dirty")"
	truncate -s 700M "$d/disk"
	[ "$how" = rescan ] || mconsole "config ubd0=rescan" || fail "$how: the guest refused the new size"
	wait_for 'grow: small' || fail "$how: no growth"
	grep -q ' 700 20 734003200 ' "$d/dirty" || fail "$how: the map of ubd.dirty= after the growth: $(cat "$d/dirty")"
	e2fsck -fn "$d/disk" >"$d/e2fsck.txt" 2>&1 || { tail -n 20 "$d/e2fsck.txt" >&2; fail "$how: e2fsck finds faults in the disk"; }
	truncate -s 600M "$d/disk"
	rc=0; wait "$kernel" || rc=$?
	kernel=""
	{ [ "$rc" = 0 ] && grep -aq 'PODOS-BOOT-OK' "$d/log"; } || fail "$how: exit $rc"
	grep -a '^grow: .* MiB, then' "$d/log" | tr -d '\r' | sed "s/^grow: /boot check $name: growth: /"
done
echo "boot check $name: growth: the disk and its mounted ext4 grew, a smaller file is refused ($((SECONDS - t0)) s)${*:+: $*}"
rm -rf "${d:?}"
