#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# What uml-inproc says on a CPU without a feature that it needs (T-158): a native
# kernel boots in QEMU (TCG, no KVM needed) with that feature off, and starts the UML
# kernel. It must end with exit code 14 and one line that names the feature, and with
# no feature off its guest must boot and power off.
#
#   kernels/linux/boot/hostcpu.sh KERNEL WORKDIR ZIG [NATIVE]
#
#   KERNEL   the uml-inproc kernel (a static program)
#   NATIVE   a bzImage of the target native-x86_64; default: that of qemu.env
#   WORKDIR  for QEMU (qemu.sh) and the files of the check
#
# Exit codes: 0 each row is as it must be, 1 one is not, 64 usage.
set -euo pipefail

[ $# -eq 3 ] || [ $# -eq 4 ] || { echo "usage: $0 KERNEL WORKDIR ZIG [NATIVE]" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
kernel="$1" work="$2" zig="$3" native="${4:-}"
. "$here/../../lib.sh"
. "$here/qemu.env"
[ -n "$native" ] || native="$(fetch "$QEMU_NATIVE_X86_64_URL" "$QEMU_NATIVE_X86_64_SHA256")"
qemu="$("$here/qemu.sh" x86_64 "$work")"
d="$work/hostcpu"
rm -rf "$d" && mkdir -p "$d/inner" "$d/outer"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/inner/init" "$here/hostcpu-init.c"
(cd "$d/inner" && echo init | cpio -o -H newc --quiet) >"$d/outer/inner.cpio"
cp "$d/inner/init" "$d/outer/init" && install -m 755 "$kernel" "$d/outer/linux"
(cd "$d/outer" && printf '%s\n' init linux inner.cpio | cpio -o -H newc --quiet) >"$d/outer.cpio"

# row NAME CPU WORDS EXIT TEXT: the CPU of QEMU, words for the native kernel, and how
# the UML kernel must end: its exit code, and a text that must be in its output.
row() {
	local log="$d/$1.log" got
	timeout -k 5 120 "$qemu" -M q35 -accel tcg -cpu "$2" -m 1G -smp 2 -nographic -no-reboot -nic none \
		-kernel "$native" -initrd "$d/outer.cpio" -append "console=ttyS0 quiet panic=-1 $3" </dev/null >"$log" 2>&1 || true
	got="$(tr -d '\r' <"$log" | sed -n 's/^.*hostcpu: \(exit [0-9]*\|signal [0-9]*\)$/\1/p' | tail -n 1)"
	if [ "$got" = "exit $4" ] && grep -aqF "$5" "$log"; then
		echo "hostcpu $1: pass: $got, $5"
	else
		echo "hostcpu $1: fail: ${got:-no end}, wanted exit $4 and: $5" >&2
		tail -n 5 "$log" | cut -c1-200 >&2
		: >"$d/bad"
	fi
}
row all-features max "" 0 "hostcpu: guest up" &
row no-fsgsbase max,-fsgsbase "" 14 "um: host: cpu: the FSGSBASE instructions" &
wait
row nofsgsbase-word max nofsgsbase 14 "um: host: cpu: the FSGSBASE instructions" &
row no-xsave max,-xsave "" 14 "um: host: cpu: XSAVE" &
wait
[ ! -e "$d/bad" ]
