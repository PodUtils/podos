#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Boot check of a podos kernel target under QEMU (TCG): boot the image with
# an initramfs whose static /init (init.c) checks the file systems and the
# virtio drivers of podvm's machine tier, then powers off.
#
#   kernels/linux/boot/check.sh TARGET IMAGE WORKDIR ZIG
#
# For pvm-host, MODDIR names a modules_install tree: the initramfs gets
# kvm-pvm.ko and its dependencies, and /init loads them (init.c).
# QEMU is the static QEMU of a podos release (qemu.sh fetches it into
# WORKDIR by the pins of qemu.env), not the QEMU of the host. The check
# passes when the console shows PODOS-BOOT-OK and QEMU stops on the
# guest's power-off within $BOOT_TIMEOUT seconds (default 300).
# For a UML target, UML_EXTRA adds words to the UML command line (for
# example vdso_hostclock=off), and the check writes the lines of the bench
# (init.c, bench.c) and the vDSO clock line of the kernel to
# WORKDIR/TARGET/bench.txt. The maplimit check of a UML target needs a host
# vm.max_map_count of at most 80000 (UML_MAPLIMIT=require: else fail);
# UML_MAPLIMIT_S is its bound in seconds (default 120). The tlbsmp check
# of uml-smp runs UML_TLBSMP_S seconds (default 10). The ext4rw check
# of a UML target needs mkfs.ext4 and e2fsck on the host (else it skips).
# The freerep check of a UML target frees 256 MiB in the guest: the memory
# file of the UML process must shrink (freerep.sh; uml_free_report=0 in
# UML_EXTRA: it must not).
# The reboot check of a UML target reboots the guest once (init.c): after
# it, no stub process may map the memory file of the first boot. With
# UML_MODE=ptrace, uml-smp runs in ptrace mode with one CPU. No
# stub may map more of the host than the list of host_maps_check
# (umlstubs.sh) permits; six short boots check the same where the host
# refuses personality() (patch 0054; not with UML_EXTRA).
# STUB_SRC names the patched arch/um/kernel/skas/stub_exe.c: in ptrace mode
# the check cuts the seccomp filter of the ptrace stub (patch 0161) out
# of it and runs it in a host test program (stubfilter.c). In seccomp
# mode it does the same with the filter of the seccomp stub
# (patch 0039, stubfilter-seccomp.c). Without STUB_SRC the check skips
# that test.
# The coverage checks of a UML target (T-071; cover.c, cover.sh): splits
# of huge pages, a fault on a mapped FUSE file, swap and zswap on a second ubd, and
# a burst of forks, after which the host counts the stub processes. For
# uml-smp a second, short boot runs with ncpus=4 (not with ncpus= in
# UML_EXTRA, in ptrace mode, or with UML_SMP4=off). Each QEMU target but
# pvm-host runs swapthp on a virtio disk (swap= names the QEMU device;
# /extra of init.c): 96 MiB under a memory.max of 32 MiB, small for TCG
# (T-081).
# BOOT_SMP is the number of CPUs under QEMU (default 2).
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail

[ $# -eq 4 ] || { echo "usage: $0 TARGET IMAGE WORKDIR ZIG" >&2; exit 64; }
target="$1" image="$2" dir="$3/$1" zig="$4"
here="$(cd "$(dirname "$0")" && pwd)"
# The parts of a UML target: its checks, its boots, and what they use.
for f in umlchecks umlboots umlmodes umlstubs cover umlsig umlnet; do
	# shellcheck disable=SC1090 # The files are in this directory.
	. "$here/$f.sh"
done
# uml-inproc has no stub process: a list and a start of its own.
[ "$target" != uml-inproc ] || exec "$here/check-inproc.sh" "$@"
# umode: the mode of the main boot; mwords: its words. UML_MODE=ptrace checks the
# ptrace mode of uml-smp, for untrusted code: build.sh runs both.
umode=seccomp mwords=(ncpus=2 seccomp=on)
[ "${UML_MODE:-}" != ptrace ] || umode=ptrace mwords=(seccomp=never)
timeout_s="${BOOT_TIMEOUT:-300}"
mem=1G

case "$target" in
pvm-guest) triple=x86_64-linux-musl
	qemu=(x86_64 -M pc -cpu max) console=ttyS0 swap=virtio-blk-pci ;;
native-x86_64) triple=x86_64-linux-musl
	qemu=(x86_64 -M pc -cpu max) console=ttyS0 swap=virtio-blk-pci ;;
native-arm64) triple=aarch64-linux-musl
	qemu=(aarch64 -M virt -cpu max) console=ttyAMA0 swap=virtio-blk-pci ;;
uml-smp | uml-smp-bbr3) triple=x86_64-linux-musl
	# UML runs as an ordinary process: no QEMU, no virtio.
	qemu=() console= ;;
pvm-host) triple=x86_64-linux-musl
	# kvm_pvm refuses to load with KPTI on.
	qemu=(x86_64 -M pc -cpu max) console="ttyS0 pti=off" ;;
tcg-arm64) triple=aarch64-linux-musl
	qemu=(aarch64 -M virt -cpu max) console=ttyAMA0 swap=virtio-blk-pci ;;
tcg-riscv64) triple=riscv64-linux-musl
	qemu=(riscv64 -M virt) console=ttyS0 swap=virtio-blk-pci ;;
tcg-loongarch64) triple=loongarch64-linux-musl
	# The device tree gives the PCI bus; /init must find this device on it.
	qemu=(loongarch64 -M virt -cpu la464 -device virtio-rng-pci) console=ttyS0 need_pci=1 swap=virtio-blk-pci ;;
tcg-ppc64le) triple=powerpc64le-linux-musl
	qemu=(ppc64 -M pseries -cpu power9) console=hvc0 swap=virtio-blk-pci ;;
tcg-s390x) triple=s390x-linux-musl
	qemu=(s390x -M s390-ccw-virtio) console=ttysclp0 swap=virtio-blk-ccw ;;
*) echo "check.sh: no boot check for target $target" >&2; exit 64 ;;
esac
if [ "${#qemu[@]}" -gt 0 ]; then
	# qemu[0] names the guest; qemu.sh prints the path of its emulator.
	qemu[0]="$("$here/qemu.sh" "${qemu[0]}" "$3")" || exit 1
fi
[ -f "$image" ] || { echo "check.sh: no image $image" >&2; exit 1; }

# add_modules MODDIR: kvm-pvm.ko and its dependencies (modules.dep lists
# them; modprobe loads them last to first) into the initramfs, with the
# load order in /modules.order.
add_modules() {
	local m line rel
	m="$(echo "$1"/lib/modules/*)"
	line="$(grep -E '(^|/)kvm-pvm\.ko[^:]*:' "$m/modules.dep")" ||
		{ echo "check.sh: no kvm-pvm module in $m" >&2; exit 1; }
	mkdir -p "$dir/root/modules"
	: >"$dir/root/modules.order"
	for rel in $(echo "${line#*:}" | tr ' ' '\n' | tac) "${line%%:*}"; do
		[ -n "$rel" ] || continue
		cp "$m/$rel" "$dir/root/modules/"
		echo "/modules/${rel##*/}" >>"$dir/root/modules.order"
	done
}

# tmpdir_expect: the kernel-log line of patch 0034 for TMPDIR=$dir/tmp,
# or nothing when $dir/tmp is a tmpfs. The kernel takes the first of
# /dev/shm and /tmp that is a tmpfs without noexec with space for mem=,
# else a memfd (patch 0065).
tmpdir_expect() {
	local d
	[ "$(stat -f -c %T "$dir/tmp")" != tmpfs ] || return 0
	for d in /dev/shm /tmp; do
		[ "$(stat -f -c %T "$d" 2>/dev/null)" = tmpfs ] || continue
		! grep -qx noexec < <(findmnt -no OPTIONS -T "$d" | tr , '\n') || continue
		[ "$(df -B1M --output=avail "$d" | tail -n 1)" -ge $((${mem%G} * 1024)) ] || continue
		echo "the memory file goes to $d (tmpfs)"
		return 0
	done
	echo "The memory file is a memfd"
}

rm -rf "$dir" && mkdir -p "$dir/root"
# Some faults depend on the CPU of the host: name it.
echo "boot check $target: host $(uname -r), $(nproc) CPUs of $(sed -n 's/^model name[^:]*: //p' /proc/cpuinfo | sed -n 1p)"
. "$here/initsrc.sh"
# shellcheck disable=SC2154 # initsrc.sh sets init_src.
"$zig" cc -target "$triple" -static -Os -o "$dir/root/init" "${init_src[@]}"
READELF="${READELF:-$(dirname "$zig")/../llvm/bin/llvm-readelf}" \
	"$here/../../../scripts/check-static.sh" "$dir/root/init" >/dev/null || exit 1
ns=()	# uml_checks sets it: a network namespace with a tap
case "$target" in uml*) uml_checks; uml_stub_filter ;; esac
[ -z "${need_pci:-}" ] || : >"$dir/root/need-pci"
# swapthp under QEMU: the swap disk is the only virtio disk, /dev/vda.
if [ -n "${swap:-}" ]; then
	truncate -s 128M "$dir/swap.img"
	qemu+=(-drive "file=$dir/swap.img,format=raw,if=none,id=swap" -device "$swap,drive=swap")
	echo "swapthp /dev/vda 96 32" >"$dir/root/extra"
fi
# The ls7a RTC of QEMU keeps its interrupt high once its counter runs, so
# tcg-loongarch64 does not read it (T-039): no clock check there.
[ -z "${no_rtc:-}" ] || : >"$dir/root/no-rtc"
if [ "$target" = pvm-host ]; then
	add_modules "${MODDIR:?MODDIR names the modules_install tree of pvm-host}"
fi
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/init.cpio.gz"

echo "boot check $target: ${qemu[*]:-} $image"
set +e
t0=$(date +%s)
run=()
if [ "${target%%-*}" = uml ]; then
	# vec0: the bess transport of podvm's uml rung (a user-space stack on
	# a Unix socket, no /dev/net/tun), to a peer that answers ARP and ICMP
	# echo (uml-net.py). vec1: the tap transport, in a new network
	# namespace whose kernel answers. /init pings each peer (net.c).
	rm -rf "$dir/bess.sock" "$dir/bess-l.sock" "$dir/uml"
	mkdir -p "$dir/uml"
	python3 -I "$here/uml-net.py" bess "$dir/bess.sock" 10.53.0.1 "$timeout_s" 2>"$dir/peer.log" &
	peer=$!
	for _ in $(seq 50); do [ -S "$dir/bess.sock" ] && break; sleep 0.1; done
	vec=("vec0:transport=bess,dst=$dir/bess.sock,src=$dir/bess-l.sock" uml_dir="$dir/uml" umid=boot "hostfs.reboot=$dir/reboot" "hostfs.freerep=$dir/freerep")
	# The words of the podos patches, with their defaults (a uml_spin=
	# that is not a number keeps the default), for the noarg check.
	vec+=(vdso_hostclock=on)
	[ "$umode" = ptrace ] || vec+=(uml_pin=1 uml_spin=auto)
	[ ! -f "$dir/ext4.img" ] || vec+=("ubd0=$dir/ext4.img")
	vec+=("ubd1=$dir/swap.img")
	# shellcheck disable=SC2206 # UML_EXTRA is a list of words.
	vec+=(${UML_EXTRA:-})
	if [ "${#ns[@]}" -gt 0 ]; then
		vec+=("vec1:transport=tap,ifname=podostap0")
		run=("${ns[@]}" sh -c 'python3 -I "$0" tap podostap0 10.53.1.1/24 && exec "$@"' "$here/uml-net.py")
	fi
fi
case "$target" in
uml*) : >"$dir/stubfd.txt"; : >"$dir/stubsec.txt"; : >"$dir/stubmaps.txt"; : >"$dir/umlvm.txt"
	stub_fds & mon=$!
	pool_watch "$dir/console.log" "$dir/uml/boot/pid" "$dir/pool.txt" & pw=$!
	"$here/freerep.sh" "$dir/freerep" "$dir/uml/boot/pid" 256 30 "$dir/freerep.txt" & frm=$! ;;
esac
case "$target" in
uml*) "${run[@]}" env TMPDIR="$dir/tmp" timeout -k 10 "$timeout_s" "$image" mem=1G "${mwords[@]}" \
	initrd="$dir/init.cpio.gz" con0=fd:0,fd:1 con=null "${vec[@]}" panic=-1 </dev/null >"$dir/console.log" 2>&1 ;;
*) timeout "$timeout_s" "${qemu[@]}" -m "$mem" -smp "${BOOT_SMP:-2}" -nographic -no-reboot \
	-kernel "$image" -initrd "$dir/init.cpio.gz" \
	-append "console=$console panic=-1 mitigations=off" </dev/null >"$dir/console.log" 2>&1 ;;
esac
rc=$?
secs=$(( $(date +%s) - t0 ))
[ -z "${peer:-}" ] || kill "$peer" 2>/dev/null
[ -z "${mon:-}" ] || { kill "$mon" 2>/dev/null; wait "$mon" 2>/dev/null; }
[ -z "${frm:-}" ] || { kill "$frm" 2>/dev/null; wait "$frm" 2>/dev/null; }
[ -z "${pw:-}" ] || { kill "$pw" 2>/dev/null; wait "$pw" 2>/dev/null; }
# A UML kernel that panics leaves its umid directory.
rm -rf "$dir/uml" "$dir/bess.sock" "$dir/bess-l.sock"
[ -z "${swap:-}" ] || rm -f "$dir/swap.img"
set -e
grep -a 'podos-boot\|PODOS-BOOT' "$dir/console.log" || true
# boot2.log: the console after the last "reboot: Restarting system", the
# boot after the reboot of a UML guest (the whole console for one boot).
# UML prints the choice of its memory file before the kernel banner.
# A guest that never reboots (each target but UML) has no such line: grep
# then exits 1, which pipefail and set -e must not take as a fault.
last="$({ grep -an 'reboot: Restarting system' "$dir/console.log" || true; } | tail -n 1 | cut -d: -f1)"
tail -n +"$((${last:-0} + 1))" "$dir/console.log" >"$dir/boot2.log"
if grep -aq 'PODOS-BOOT-OK' "$dir/console.log" && [ "$rc" = 124 ]; then
	# podvm ends a machine when the guest powers off: the kernel must do it.
	echo "boot check $target: fail: /init passed, but the guest did not power off (qemu stopped by timeout after ${secs} s)" >&2
	exit 1
fi
# A UML kernel reports its user-space mode in one fixed kernel-log line
# (patch linux-7.4/0005); podvm reads it from /dev/kmsg.
case "$target" in
uml-*) mode_line="UML userspace mode: seccomp, ncpus 2" trust_line="UML untrusted code: no, each program can act as root of the guest"
	[ "$umode" != ptrace ] || mode_line="UML userspace mode: ptrace, ncpus 1" trust_line="UML untrusted code: yes, inside an outer sandbox" ;;
*) mode_line="" trust_line="" ;;
esac
if [ -n "$trust_line" ] && ! grep -aqF "$trust_line" "$dir/boot2.log"; then
	echo "boot check $target: fail: no kernel-log line \"$trust_line\" (patch 0163)" >&2
	exit 1
fi
if [ -n "$mode_line" ] && ! grep -aqF "$mode_line" "$dir/boot2.log"; then
	echo "boot check $target: fail: no kernel-log line \"$mode_line\"" >&2
	exit 1
fi
[ -z "$mode_line" ] || echo "boot check $target: kernel log: $mode_line"
# pgtables (nxjump.c) makes the kernel report each count below zero.
if [ -n "$mode_line" ] && neg="$(grep -a 'vmstat_refresh: .* -[0-9]' "$dir/console.log")"; then
	echo "boot check $target: fail: a count of the kernel is below zero: $(echo "$neg" | sed -n 1,2p | tr '\n' ' ')" >&2
	exit 1
fi
# A poll of the vector driver that used its whole budget is not complete
# (patch 0011; the burst of vecnet.c).
if [ -n "$mode_line" ] && grep -aq 'Budget exhausted after napi rescheduled' "$dir/console.log"; then
	echo "boot check $target: fail: the vector driver completes a poll that used its whole budget" >&2
	exit 1
fi
# The self test of patch 0051: a wrong fixup panics, no line means no test.
if [ -n "$mode_line" ] && ! grep -aqF "UML exception table: self test passed" "$dir/boot2.log"; then
	echo "boot check $target: fail: no kernel-log line of the self test of the exception table (patch 0051)" >&2
	exit 1
fi
# The self test of patch 0075: an irq_work in a timer leaves the interrupts on.
if [ -n "$mode_line" ] && ! grep -aqF "UML irq_work: self test passed" "$dir/boot2.log"; then
	echo "boot check $target: fail: no kernel-log line of the self test of the irq_work (patch 0075)" >&2
	exit 1
fi
if [ "${target%%-*}" = uml ]; then
	{
		echo "target $target, $umode mode, $(nproc) host CPUs, UML: ${UML_EXTRA:-no extra words}"
		grep -a 'vDSO clock:' "$dir/boot2.log" | sed 's/^.*\(vDSO clock:\)/\1/' || echo "vDSO clock: system call (no kernel-log line)"
		# The CPU pairing of seccomp mode (patch 0033, T-066).
		grep -a 'UML CPU pinning:' "$dir/boot2.log" | sed 's/^.*\(UML CPU pinning:\)/\1/' || true
		grep -a '^podos-bench:' "$dir/console.log" | sed 's/^podos-bench: //'
	} >"$dir/bench.txt"
	sed 's/^/boot check bench: /' "$dir/bench.txt"
fi
if [ -n "${tmp_expect:-}" ]; then
	if ! grep -aqF "$tmp_expect" "$dir/boot2.log"; then
		echo "boot check $target: fail: TMPDIR=$dir/tmp: no kernel-log line \"$tmp_expect\"" >&2
		exit 1
	fi
	echo "boot check $target: tmpdir: kernel log: $(grep -aF "$tmp_expect" "$dir/boot2.log" | sed -n 1p)"
fi
if [ -f "$dir/ext4.img" ] && grep -aq 'podos-boot: ext4rw: .* unmounted' "$dir/console.log"; then
	if ! e2fsck -fn "$dir/ext4.img" >"$dir/e2fsck.txt" 2>&1; then
		sed 's/^/boot check: e2fsck: /' "$dir/e2fsck.txt" >&2
		echo "boot check $target: fail: e2fsck finds faults in the ext4 that the guest wrote (crc32c?)" >&2
		exit 1
	fi
	echo "boot check $target: ext4rw: e2fsck -fn of the host finds no fault in the ext4 that the guest wrote (metadata_csum)"
fi
if grep -aq 'podos-boot: maplimit' "$dir/console.log"; then
	echo "boot check $target: maplimit: kernel log: $(grep -a 'the host refused a mapping' "$dir/console.log" | sed 's/^.*UML: //' | sed -n 1p || true)"
fi
if [ "${target%%-*}" = uml ]; then
	uml_results
	uml_more_boots
fi
# What the kernel says of a fault of its own: no target may have such a line.
. "$here/klog.sh"
if faults="$(kernel_faults "$dir/console.log")"; then
	echo "boot check $target: a fault in the kernel log:" >&2
	echo "$faults" >&2
	exit 1
fi
if grep -aq 'PODOS-BOOT-OK' "$dir/console.log"; then
	# Not "&&": set -e does not work in a function of such a list.
	if [ "${target%%-*}" = uml ]; then uml_last_boots; fi
	# The facts of the boots for artifact.json (T-085).
	# record.sh boots both modes itself, after the check of seccomp mode.
	[ "${UML_MODE:-}" = ptrace ] || "$here/record.sh" "$target" "$image" "$3" "$zig" || exit 1
	echo "boot check $target: pass in ${secs} s, from start to power-off (qemu exit $rc)"
	exit 0
fi
echo "boot check $target: fail after ${secs} s (qemu exit $rc); the console (at most its last 600 lines):" >&2
tail -n 600 "$dir/console.log" >&2
exit 1
