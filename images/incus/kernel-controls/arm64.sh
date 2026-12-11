#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Boot two read-only inputs; print the full serial console to stdout.
set -euo pipefail
if [ "$#" != 3 ]; then
	echo "usage: bash $0 QEMU-SYSTEM-AARCH64 KERNEL-IMAGE AGENT-BOX-ARM64.EXT4" >&2
	exit 64
fi
qemu=$(realpath -e -- "$1")
kernel=$(realpath -e -- "$2")
rootfs=$(realpath -e -- "$3")
test -x "$qemu" && test -f "$kernel" && test -f "$rootfs" || exit 64
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
# Fixed local paths avoid treating commas in the input paths as QEMU options.
ln -s "$kernel" "$tmp/Image"
ln -s "$rootfs" "$tmp/root.ext4"
{
	echo "exec /usr/bin/python3 -IB - <<'PODOS_KERNEL_CONTROLS_PY'"
	cat "$here/probe.py"
	echo PODOS_KERNEL_CONTROLS_PY
} >"$tmp/probe"
truncate -s %512 "$tmp/probe"  # a whole number of virtio-blk sectors
(
	cd "$tmp"
	timeout --kill-after=5s 90s "$qemu" -nodefaults -machine virt -cpu max \
		-accel tcg -m 512M -smp 2 -nographic -monitor none -serial stdio \
		-no-reboot -nic none -kernel Image \
		-drive file=root.ext4,if=virtio,format=raw,readonly=on \
		-drive file=probe,if=virtio,format=raw,readonly=on \
		-append 'root=/dev/vda ro rootflags=noload console=ttyAMA0 panic=-1 podos.incus_controls=1 init=/bin/sh -- /dev/vdb' \
		</dev/null | tr -d '\r' | tee console.log
	# A zero QEMU exit also occurs after a guest panic with -no-reboot.
	! grep -q '^PODOS-ARM64-CONTROLS FAIL:' console.log || exit 1
	grep -Fxq 'PODOS-ARM64-CONTROLS PASS' console.log
	grep -Fq "reboot: Power down" console.log
)
