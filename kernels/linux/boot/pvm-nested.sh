#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Boot a pvm-guest kernel under a pvm-host kernel: QEMU runs the host, the
# host loads kvm-pvm.ko, and a static QEMU inside it runs the guest with
# KVM (pvm-outer.c). The guest runs the /init of the boot check (init.c)
# with 2 CPUs: the same checks as pvm-guest under TCG. The kernel log of the
# host must hold no warning after the run.
#
#   kernels/linux/boot/pvm-nested.sh HOST-IMAGE HOST-MODULES GUEST-IMAGE WORKDIR ZIG
#
#   HOST-IMAGE    the bzImage of pvm-host
#   HOST-MODULES  a tree with lib/modules/RELEASE of pvm-host
#   GUEST-IMAGE   the bzImage of pvm-guest
#
# After the boot check, small guests (pvm-guest.c, pvm-tests.c) test the
# faults of T-116: "stale" and "stale-nopcid" (a user page that is gone, with
# and without PCID), "recycle" (a process reads the memory of another), "cpuid"
# (CPUID faulting stays in the guest), "idle" (a root outside of the memory ends
# the guest, not the host) and "bench". "abi" (pvm-abi.c) and "stress" (pvm-stress.c)
# have a small VMM of their own (pvm-vm.c) and no Linux guest: they use the interface
# in the ways that a hostile guest can.
#
# Variables: PVM_ACCEL (kvm, the default, or tcg), PVM_TESTS (the guests to
# run, default all), PVM_LEVELS (4 or 5: the page table levels of the host; the
# check fails when the host has others; default: those of the CPU), PVM_CPU (the
# CPU of the host VM), PVM_GUEST_CPU (the CPU of the guests, default host; with
# la57=off a guest has 4 levels on each host), PVM_APPEND (more words for the
# host kernel), BOOT_TIMEOUT (seconds, default 900), GUEST_INIT (a directory of
# source files for the /init of the guest; default: this directory).
# TCG has no PCID and no CPUID faulting: "stale", "recycle" and "cpuid" prove
# nothing there. It has 5-level paging on each machine.
# With KVM the host VM has no VMX and no SVM: kvm_pvm must do the work.
# Exit codes: 0 pass, 1 fail, 3 no usable /dev/kvm (nothing ran), 64 usage.
set -euo pipefail

[ $# -eq 5 ] || { echo "usage: $0 HOST-IMAGE HOST-MODULES GUEST-IMAGE WORKDIR ZIG" >&2; exit 64; }
host="$(realpath "$1")" mods="$(realpath "$2")" guest="$(realpath "$3")" zig="$5"
mkdir -p "$4/pvm-nested"
dir="$(realpath "$4/pvm-nested")"
here="$(cd "$(dirname "$0")" && pwd)"
src="${GUEST_INIT:-$here}"
qemu="$("$here/qemu.sh" x86_64 "$4")"

pack() { # pack DIR FILE: an initramfs
	(cd "$1" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -1n >"$2"
}
rm -rf "$dir" && mkdir -p "$dir/guest" "$dir/small" "$dir/host/args" "$dir/host/modules" "$dir/host/qemu/bin" "$dir/host/qemu/share/qemu"
cfiles=()
. "$here/initsrc.sh"
# shellcheck disable=SC2154 # initsrc.sh sets init_src.
for f in "${init_src[@]}"; do
	f="$src/${f##*/}"
	[ ! -f "$f" ] || cfiles+=("$f")
done
"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/guest/init" "${cfiles[@]}"
pack "$dir/guest" "$dir/guest.cpio.gz"
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -o "$dir/small/init" "$here/pvm-guest.c"
pack "$dir/small" "$dir/host/small.cpio.gz"

"$zig" cc -target x86_64-linux-musl -static -Os -Wall -o "$dir/host/init" "$here"/pvm-{outer,tests,vm,abi,stress}.c
m="$(echo "$mods"/lib/modules/*)"
[ -f "$m/modules.dep" ] || depmod -b "$mods" "${m##*/}"
line="$(grep -E '(^|/)kvm-pvm\.ko[^:]*:' "$m/modules.dep")" || { echo "pvm-nested: no kvm-pvm module in $m" >&2; exit 1; }
for rel in $(echo "${line#*:}" | tr ' ' '\n' | tac) "${line%%:*}"; do
	f="${rel##*/}"
	cp "$m/$rel" "$dir/host/modules/$f"
	case "$f" in *.xz) xz -d "$dir/host/modules/$f"; f="${f%.xz}" ;; *.zst) zstd -q -d --rm "$dir/host/modules/$f"; f="${f%.zst}" ;; esac
	echo "/modules/$f" >>"$dir/host/modules.order"
done
cp "$qemu" "$dir/host/qemu/bin/qemu"
for f in qboot.rom bios-256k.bin linuxboot_dma.bin linuxboot.bin kvmvapic.bin pvh.bin efi-virtio.rom vgabios-stdvga.bin; do
	[ ! -f "${qemu%/bin/*}/share/qemu/$f" ] || cp "${qemu%/bin/*}/share/qemu/$f" "$dir/host/qemu/share/qemu/"
done
cp "$guest" "$dir/host/guest-image"
# The host prints it before the boot of the guest: bootreq.py --boot reads it.
sha256sum <"$guest" | cut -d' ' -f1 >"$dir/host/guest-image.sha256"
cp "$dir/guest.cpio.gz" "$dir/host/guest.cpio.gz"
# The guest boots with qboot: PVM-SECURITY.md allows no other firmware.
args() { # args NAME CPUS SERIAL INITRD APPEND [MORE...]: the QEMU command of a guest
	local name="$1" cpus="$2" serial="$3" initrd="$4" append="$5"
	shift 5
	printf '%s\n' /qemu/bin/qemu -accel kvm -M q35 -cpu "${PVM_GUEST_CPU:-host}" -m 1G -smp "$cpus" -bios qboot.rom -nodefaults -no-reboot \
		-display none -serial "$serial" -kernel /guest-image -initrd "$initrd" \
		-append "console=ttyS0 panic=-1 $append" "$@" >"$dir/host/args/$name"
}
args boot 2 stdio /guest.cpio.gz ""
args stale 1 file:/tmp/stale.log /small.cpio.gz pvmtest=stale
args stale-nopcid 1 file:/tmp/stale-nopcid.log /small.cpio.gz "pvmtest=stale nopcid"
args recycle 1 file:/tmp/recycle.log /small.cpio.gz pvmtest=recycle
args cpuid 1 file:/tmp/cpuid.log /small.cpio.gz pvmtest=cpuid
args bench 1 file:/tmp/bench.log /small.cpio.gz pvmtest=bench
args idle 1 file:/tmp/idle.log /small.cpio.gz pvmtest=idle -gdb unix:/tmp/gdb,server=on,wait=off
tests="${PVM_TESTS:-boot stale stale-nopcid recycle cpuid bench idle abi stress}"
for t in $tests; do
	[ "$t" = abi ] || [ "$t" = stress ] || [ -f "$dir/host/args/$t" ] || { echo "pvm-nested: PVM_TESTS: no test $t" >&2; exit 64; }
	echo "$t" >>"$dir/host/tests"
done
pack "$dir/host" "$dir/host.cpio.gz"

accel="${PVM_ACCEL:-kvm}"
if [ "$accel" = kvm ] && { [ ! -r /dev/kvm ] || [ ! -w /dev/kvm ]; }; then
	echo "pvm-nested: no usable /dev/kvm: the check did not run" >&2
	exit 3
fi
case "$accel" in
kvm) cpu="${PVM_CPU:-host,vmx=off,svm=off}" ;;
tcg) cpu="${PVM_CPU:-max,vmx=off,svm=off}" ;;
*) echo "pvm-nested: PVM_ACCEL=$accel is not kvm or tcg" >&2; exit 64 ;;
esac
case "${PVM_LEVELS:-}" in
"") ;;
4) cpu="$cpu,la57=off" ;;
5) cpu="$cpu,la57=on" ;;
*) echo "pvm-nested: PVM_LEVELS=$PVM_LEVELS is not 4 or 5" >&2; exit 64 ;;
esac
echo "pvm-nested: $accel, -cpu $cpu, host ${host##*/} ${m##*/}, guest ${guest##*/}"
t0=$(date +%s) rc=0
timeout "${BOOT_TIMEOUT:-900}" "$qemu" -accel "$accel" -M q35 -cpu "$cpu" -m 4G -smp 4 -nodefaults -display none -serial stdio \
	-no-reboot -kernel "$host" -initrd "$dir/host.cpio.gz" \
	-append "console=ttyS0 panic=-1 pti=off fred=off ${PVM_APPEND:-}" </dev/null >"$dir/console.log" 2>&1 || rc=$?
grep -a 'podos-pvm\|pvm-guest:\|podos-boot\|PODOS-BOOT\|PVM-HOST\|kvm_pvm\|WARNING: \|BUG: \|unchecked MSR' "$dir/console.log" || true
case " $tests " in *" boot "*) boot=PODOS-BOOT-OK ;; *) boot=PVM-HOST-OK ;; esac
if grep -aq "$boot" "$dir/console.log" && grep -aq "kvm_pvm is loaded, ${PVM_LEVELS:-[45]}-level" "$dir/console.log" && grep -aq 'PVM-HOST-OK' "$dir/console.log" && [ "$rc" = 0 ]; then
	echo "pvm-nested: pass in $(($(date +%s) - t0)) s ($accel)"
	exit 0
fi
echo "pvm-nested: fail after $(($(date +%s) - t0)) s (qemu exit $rc); the last console lines:" >&2
tail -n 60 "$dir/console.log" >&2
exit 1
