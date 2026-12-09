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
# "seccomp=off ncpus=1" in UML_EXTRA, uml-smp runs in ptrace mode; in
# ptrace mode no stub may map the host [stack] or an anonymous page, and
# only uml with the host clock (patch 0041) may map the host [vdso] and
# [vvar].
# For uml, STUB_SRC names the patched arch/um/kernel/skas/stub_exe.c:
# the check cuts the seccomp filter of the ptrace stub (patch 0026) out
# of it and runs it in a host test program (stubfilter.c). For uml-smp
# and uml-smp-bbr3 it does the same with the filter of the seccomp stub
# (patch 0039, stubfilter-seccomp.c). Without STUB_SRC the check skips
# that test.
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail

[ $# -eq 4 ] || { echo "usage: $0 TARGET IMAGE WORKDIR ZIG" >&2; exit 64; }
target="$1" image="$2" dir="$3/$1" zig="$4"
here="$(cd "$(dirname "$0")" && pwd)"
timeout_s="${BOOT_TIMEOUT:-300}"
mem=1G

case "$target" in
pvm-guest) triple=x86_64-linux-musl
	qemu=(x86_64 -M pc -cpu max) console=ttyS0 ;;
native-x86_64) triple=x86_64-linux-musl
	qemu=(x86_64 -M pc -cpu max) console=ttyS0 ;;
native-arm64) triple=aarch64-linux-musl
	qemu=(aarch64 -M virt -cpu max) console=ttyAMA0 ;;
uml | uml-smp | uml-smp-bbr3) triple=x86_64-linux-musl
	# UML runs as an ordinary process: no QEMU, no virtio.
	qemu=() console= ;;
pvm-host) triple=x86_64-linux-musl
	# kvm_pvm refuses to load with KPTI on.
	qemu=(x86_64 -M pc -cpu max) console="ttyS0 pti=off" ;;
tcg-arm64) triple=aarch64-linux-musl
	qemu=(aarch64 -M virt -cpu max) console=ttyAMA0 ;;
tcg-riscv64) triple=riscv64-linux-musl
	qemu=(riscv64 -M virt) console=ttyS0 ;;
tcg-loongarch64) triple=loongarch64-linux-musl
	# The device tree gives the PCI bus; /init must find this device on it.
	qemu=(loongarch64 -M virt -cpu la464 -device virtio-rng-pci) console=ttyS0 need_pci=1 ;;
tcg-ppc64le) triple=powerpc64le-linux-musl
	qemu=(ppc64 -M pseries -cpu power9) console=hvc0 ;;
tcg-s390x) triple=s390x-linux-musl
	qemu=(s390x -M s390-ccw-virtio) console=ttysclp0 ;;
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
# /dev/shm and /tmp that is a tmpfs without noexec with space for mem=.
tmpdir_expect() {
	local d
	[ "$(stat -f -c %T "$dir/tmp")" != tmpfs ] || return 0
	for d in /dev/shm /tmp; do
		[ "$(stat -f -c %T "$d" 2>/dev/null)" = tmpfs ] || continue
		! findmnt -no OPTIONS -T "$d" | tr , '\n' | grep -qx noexec || continue
		[ "$(df -B1M --output=avail "$d" | tail -n 1)" -ge $((${mem%G} * 1024)) ] || continue
		echo "the memory file goes to $d (tmpfs)"
		return 0
	done
	echo "Warning: tempdir $dir/tmp is not on tmpfs"
}

rm -rf "$dir" && mkdir -p "$dir/root"
"$zig" cc -target "$triple" -static -Os -o "$dir/root/init" "$here/init.c" "$here/kcheck.c" "$here/net.c" "$here/bench.c" "$here/umlmem.c" "$here/tlbsmp.c" "$here/hostvdso.c"
READELF="${READELF:-$(dirname "$zig")/../llvm/bin/llvm-readelf}" \
	"$here/../../../scripts/check-static.sh" "$dir/root/init" >/dev/null || exit 1
case "$target" in
uml*)
	# The checks of a UML guest (init.c, /checks). The reboot comes first.
	mkdir -p "$dir/reboot"
	echo "reboot $dir/reboot" >"$dir/root/checks"
	printf '%s\n' "fs ext4" "fs overlay" "fs squashfs" "fs erofs" "fs tmpfs" "fs fuse" "fs cgroup2" \
		"fs hostfs" "net vec0 10.53.0.2/24 10.53.0.1" "cpu 300" \
		"file /sys/module/zswap/parameters/enabled Y" \
		"file /sys/module/zswap/parameters/compressor zstd" \
		"file /proc/sys/net/ipv4/tcp_congestion_control bbr" \
		"file /proc/sys/net/core/default_qdisc fq" "file /sys/kernel/mm/lru_gen/enabled 0x" \
		"file /sys/kernel/mm/transparent_hugepage/enabled [always]" \
		>>"$dir/root/checks"
	# The kernel must take each word of the UML command line that it uses,
	# not give it to init as an argument or a variable (T-076).
	printf '%s\n' "noarg uml_" "noarg vdso_hostclock" >>"$dir/root/checks"
	# tlbsmp (T-067): a TLB flush on one UML CPU must stop the guest code
	# of the same MM on the other CPU before it returns (patch 0037).
	# UML_TLBSMP_S is its time in seconds (default 10).
	# It needs 2 UML CPUs: not with ncpus=1 in UML_EXTRA.
	case "$target ${UML_EXTRA:-} " in uml\ * | *" ncpus=1 "*) ;; *) echo "tlbsmp ${UML_TLBSMP_S:-10}" >>"$dir/root/checks" ;; esac
	# The vDSO clocks agree with the system call; then the bench (bench.c)
	# prints the cost of a few operations, about 300 ms each. Its lines go
	# to bench.txt, which build.sh dist keeps as an asset.
	# "idle": /init sleeps while stub_fds lists the FDs of the stub
	# processes (T-061).
	# hostvdso (T-060): guest code reaches the host vDSO of the stub only
	# for the clock; for uml no other host page above TASK_SIZE.
	printf '%s\n' "vdso" "hostvdso $([ "$target" = uml ] && echo 1 || echo 0)" "idle 1500" "bench 300" >>"$dir/root/checks"
	# freerep (T-069): the guest touches and frees 256 MiB; the memory
	# file of the UML process on the host must shrink by 3/4 of it in 30 s
	# (patch 0040; freerep.sh). With uml_free_report=0 it must not.
	rm -rf "$dir/freerep" && mkdir -p "$dir/freerep"
	echo "freerep 256 $dir/freerep 30" >>"$dir/root/checks"
	# maplimit (T-064): 4096 scattered guest pages more than the host
	# vm.max_map_count allows must make progress in UML_MAPLIMIT_S
	# seconds. A host limit above 80000 needs more memory than the guest
	# has (1 GiB): the check skips, and UML_MAPLIMIT=require makes that a
	# failure (CI sets the limit to 65530).
	# ext4rw (T-065): the guest writes to an ext4 (metadata_csum) that
	# mkfs.ext4 of the host made; e2fsck of the host reads it after the
	# run. The crc32c of the kernel and of e2fsprogs must agree.
	rm -f "$dir/ext4.img"
	if command -v mkfs.ext4 >/dev/null && command -v e2fsck >/dev/null &&
		truncate -s 64M "$dir/ext4.img" && mkfs.ext4 -q -F -O metadata_csum -E lazy_itable_init=0,lazy_journal_init=0 "$dir/ext4.img"; then
		echo "ext4rw /dev/ubda 2000" >>"$dir/root/checks"
	else
		rm -f "$dir/ext4.img"
		echo "boot check $target: ext4rw: skipped: no mkfs.ext4 or e2fsck on the host"
	fi
	maplim="$(cat /proc/sys/vm/max_map_count 2>/dev/null || echo 0)"
	if [ "$maplim" -gt 0 ] && [ "$maplim" -le 80000 ]; then
		echo "maplimit $((maplim + 4096)) ${UML_MAPLIMIT_S:-120}" >>"$dir/root/checks"
	elif [ "${UML_MAPLIMIT:-}" = require ]; then
		echo "check.sh: UML_MAPLIMIT=require, but the host vm.max_map_count is $maplim (not 1 to 80000)" >&2; exit 1
	else
		echo "boot check $target: maplimit: skipped: the host vm.max_map_count is $maplim (not 1 to 80000)"
	fi
	# tmpdir (T-063): the guest runs with TMPDIR in WORKDIR. When that is
	# not a tmpfs, the kernel must put its memory file on a usable tmpfs
	# (patch 0034): a file on a disk makes the guest stall.
	mkdir -p "$dir/tmp"
	tmp_expect="$(tmpdir_expect)"
	[ -n "$tmp_expect" ] || echo "boot check $target: tmpdir: skipped: $dir/tmp is a tmpfs"
	# The BBRv3 variant offers bbr3 beside the default bbr (call C4).
	[ "$target" != uml-smp-bbr3 ] ||
		echo "file /proc/sys/net/ipv4/tcp_available_congestion_control bbr3" >>"$dir/root/checks"
	# The tap transport needs a network namespace in which uml-net.py can
	# make a tap (/dev/net/tun and CAP_NET_ADMIN): as root, or as the root
	# of a user namespace. A trial in a throwaway namespace picks the
	# first that works. Without one the check skips tap; UML_TAP=require
	# makes that a failure.
	ns=()
	for n in "unshare -n" "unshare --map-root-user -n"; do
		# shellcheck disable=SC2086 # $n is a command and its options.
		if $n python3 -I "$here/uml-net.py" tap podostap0 10.53.1.1/24 2>/dev/null; then
			read -ra ns <<<"$n"
			break
		fi
	done
	if [ "${#ns[@]}" -gt 0 ]; then
		echo "net vec1 10.53.1.2/24 10.53.1.1" >>"$dir/root/checks"
	elif [ "${UML_TAP:-}" = require ]; then
		echo "check.sh: UML_TAP=require, but no network namespace with a tap (unshare -n, unshare -rn)" >&2; exit 1
	else
		echo "boot check $target: tap: skipped: no network namespace with a tap (unshare -n, unshare -rn)"
	fi
	;;
esac
# The seccomp filter of the ptrace stub (T-062): a host test program
# with the filter code of the tree. It must kill remap_file_pages() and
# a growing mremap(), and must not see a call that PTRACE_SYSEMU traps.
if [ "$target" = uml ] && [ -n "${STUB_SRC:-}" ]; then
	mkdir -p "$dir/stubfilter"
	awk '/^enum \{$/ { getline n; if (n ~ /SPF_ARCH,/) { on = 1; print; print n; next } }
		on { print } on && f && /^}$/ { exit } /^static __always_inline long ptrace_filter_install/ { f = 1 }' \
		"$STUB_SRC" >"$dir/stubfilter/spf.inc"
	grep -q 'ptrace_filter_install' "$dir/stubfilter/spf.inc" ||
		{ echo "boot check $target: fail: no ptrace_filter_install() in $STUB_SRC (patch 0026)" >&2; exit 1; }
	"$zig" cc -target x86_64-linux-musl -static -O2 -I"$dir/stubfilter" -o "$dir/stubfilter/stubfilter" "$here/stubfilter.c"
	if ! timeout 60 "$dir/stubfilter/stubfilter" >"$dir/stubfilter/log.txt" 2>&1; then
		sed 's/^/boot check: /' "$dir/stubfilter/log.txt" >&2
		echo "boot check $target: fail: the seccomp filter of the ptrace stub (stubfilter.c)" >&2
		exit 1
	fi
	echo "boot check $target: stub filter: $(grep -c '^stubfilter: pass' "$dir/stubfilter/log.txt") cases pass (remap_file_pages, mremap growth: killed; PTRACE_SYSEMU: not filtered)"
elif [ "$target" = uml ]; then
	echo "boot check $target: stub filter: skipped: no STUB_SRC"
fi
# The seccomp filter of the seccomp stub (T-068): a host test program
# with the filter code of the tree. An mmap() or a munmap() from the stub
# code page must keep below the stub, an mmap() must use FD 3 and
# MAP_SHARED | MAP_FIXED, and a guest call must be trapped, not killed.
case "$target" in
uml-smp | uml-smp-bbr3)
	if [ -n "${STUB_SRC:-}" ]; then
		mkdir -p "$dir/stubfilter"
		awk '/^ \* The seccomp filter of the stub in seccomp mode\.$/ { c = 1 } c && /^enum \{$/ { on = 1 }
			on { print } on && f && /^}$/ { exit } /^static __always_inline long seccomp_filter_install/ { f = 1 }' \
			"$STUB_SRC" >"$dir/stubfilter/ssf.inc"
		grep -q 'seccomp_filter_install' "$dir/stubfilter/ssf.inc" ||
			{ echo "boot check $target: fail: no seccomp_filter_install() in $STUB_SRC (patch 0039)" >&2; exit 1; }
		"$zig" cc -target x86_64-linux-musl -static -O2 -I"$dir/stubfilter" -o "$dir/stubfilter/stubfilter-seccomp" "$here/stubfilter-seccomp.c"
		if ! timeout 60 "$dir/stubfilter/stubfilter-seccomp" >"$dir/stubfilter/log.txt" 2>&1; then
			sed 's/^/boot check: /' "$dir/stubfilter/log.txt" >&2
			echo "boot check $target: fail: the seccomp filter of the seccomp stub (stubfilter-seccomp.c)" >&2
			exit 1
		fi
		echo "boot check $target: stub filter: $(grep -c '^stubfilter-seccomp: pass' "$dir/stubfilter/log.txt") cases pass (mmap, munmap over the stub or with another FD or flags: killed; guest calls: trapped)"
	else
		echo "boot check $target: stub filter: skipped: no STUB_SRC"
	fi
	;;
esac
[ -z "${need_pci:-}" ] || : >"$dir/root/need-pci"
# The ls7a RTC of QEMU keeps its interrupt high once its counter runs, so
# tcg-loongarch64 does not read it (T-039): no clock check there.
[ -z "${no_rtc:-}" ] || : >"$dir/root/no-rtc"
if [ "$target" = pvm-host ]; then
	add_modules "${MODDIR:?MODDIR names the modules_install tree of pvm-host}"
fi
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/init.cpio.gz"

# stub_fds: when /init prints its "idle" line, list the FDs of each stub
# process (uml-userspace, a child of the UML process) three times, 0.4 s
# apart, into $dir/stubfd.txt: "SAMPLE STUBPID FD:TARGET ...". Bounded by
# $timeout_s; it ends early when the UML process ends. It also writes
# the Seccomp: value of each stub to $dir/stubsec.txt (T-062), and to
# $dir/stubmaps.txt the memory files (DIR/vm_file-* or, with O_TMPFILE,
# DIR/#INODE) and the host [vdso], [vvar], [vvar_vclock] and [stack] that
# each stub maps, and [anon] for a mapping with no name: the rest of the
# start stack of the stub (the host names it [stack] only while it holds
# the start of the stack, which the stub pages replace);
# $dir/umlvm.txt gets the memory file of the UML process.
stub_fds() {
	local out="$dir/stubfd.txt" uml="" i p c pp f t fds
	for _ in $(seq $((timeout_s * 10))); do
		grep -aq 'podos-boot: idle' "$dir/console.log" 2>/dev/null && break
		if [ -z "$uml" ]; then uml="$(cat "$dir/uml/boot/pid" 2>/dev/null)"
		elif ! [ -d "/proc/$uml" ]; then return 0; fi
		sleep 0.1
	done
	uml="$(cat "$dir/uml/boot/pid" 2>/dev/null)" || return 0
	awk '$6 ~ /\/(vm_file-|#[0-9]+$)/ { print $6; exit }' "/proc/$uml/maps" >"$dir/umlvm.txt" 2>/dev/null
	for i in 1 2 3; do
		for p in /proc/[0-9]*; do
			read -r _ c _ pp _ <"$p/stat" 2>/dev/null || continue
			if [ "$c" != "(uml-userspace)" ] || [ "$pp" != "$uml" ]; then continue; fi
			fds=""
			for f in "$p"/fd/*; do
				if [ -L "$f" ]; then t="$(readlink "$f")"; fds="$fds ${f##*/}:${t// /_}"; fi
			done
			echo "$i ${p#/proc/}$fds" >>"$out"
			# The seccomp mode of the stub: 2 (a filter) in both modes.
			echo "$i ${p#/proc/} $(awk '$1 == "Seccomp:" { print $2 }' "$p/status" 2>/dev/null)" >>"$dir/stubsec.txt"
			echo "$i ${p#/proc/} $(awk '$6 ~ /\/(vm_file-|#[0-9]+$)|^\[(vdso|vvar|vvar_vclock|stack)\]$/ { m[$6] = 1 } NF < 6 { m["[anon]"] = 1 }
				END { for (k in m) printf " %s", k }' "$p/maps" 2>/dev/null)" >>"$dir/stubmaps.txt"
		done
		sleep 0.4
	done
}

# uml_maps_check: after the reboot of the guest (init.c), a stub that maps
# a memory file other than that of the UML process is a stub of the first
# boot (T-074). In ptrace mode the guest code runs in the stub: it must not
# map the host [stack] or [anon]; it maps the host [vdso] and [vvar] only for the
# host clock of uml (patch 0041, T-060), and then each stub must.
uml_maps_check() {
	local cur stale hostmaps pin1 pin2
	if ! grep -aq 'podos-boot: reboot: second boot' "$dir/console.log"; then
		echo "boot check $target: fail: the guest did not boot a second time after its reboot" >&2
		exit 1
	fi
	cur="$(cat "$dir/umlvm.txt")"
	stale="$(awk -v cur="$cur" '{ for (i = 3; i <= NF; i++) if ($i !~ /^\[/ && $i != cur) print "stub " $2 " maps " $i }' \
		"$dir/stubmaps.txt" | sort -u)"
	echo "boot check $target: reboot: $(awk '$1 == 1' "$dir/stubmaps.txt" | wc -l) stubs; memory file ${cur:-none}; stubs of the first boot: ${stale:-none}" | tr '\n' ' '
	echo
	if [ -z "$cur" ] || [ -n "$stale" ]; then
		echo "boot check $target: fail: after the reboot, a stub maps the memory file of the first boot, or no memory file found" >&2
		exit 1
	fi
	# The pin of CPU 0 (patch 0033) must not go on to the next boot.
	pin2="$(grep -ac 'UML CPU pinning: on' "$dir/boot2.log" || true)"
	pin1=$(( $(grep -ac 'UML CPU pinning: on' "$dir/console.log" || true) - pin2 ))
	if [ "$pin1" != "$pin2" ]; then
		echo "boot check $target: fail: UML CPU pinning: $pin1 CPUs on in the first boot, $pin2 after the reboot" >&2
		exit 1
	fi
	grep -aq 'UML userspace mode: ptrace' "$dir/boot2.log" || return 0
	hc=0; [ "$target" != uml ] || ! grep -aq "vDSO clock: the host's" "$dir/boot2.log" || hc=1
	hostmaps="$(awk -v hc=$hc '{ v = 0; for (i = 3; i <= NF; i++) { if ($i == "[vdso]") v = 1; if ($i ~ /^\[/ && !(hc && $i ~ /^\[(vdso|vvar|vvar_vclock)\]$/)) print "stub " $2 " maps " $i }
		if (hc && !v) print "stub " $2 " has no [vdso]" }' "$dir/stubmaps.txt" | sort -u)"
	hm="$(awk '{ for (i = 3; i <= NF; i++) if ($i ~ /^\[/) n[$i]++ } END { for (k in n) { printf "%s%s x%s", s, k, n[k]; s = ", " } }' "$dir/stubmaps.txt")"
	echo "boot check $target: ptrace mode: host mappings in the stubs (host clock $hc): ${hm:-none}${hostmaps:+; fault: ${hostmaps//$'\n'/, }}"
	if [ -n "$hostmaps" ]; then
		echo "boot check $target: fail: in ptrace mode a stub maps the host [stack] or [anon], or a host [vdso] or [vvar] without the host clock of uml" >&2
		exit 1
	fi
}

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
	vec=("vec0:transport=bess,dst=$dir/bess.sock,src=$dir/bess-l.sock" uml_dir="$dir/uml" umid=boot)
	# The words of the podos patches, with their defaults (a uml_spin=
	# that is not a number keeps the default), for the noarg check.
	vec+=(vdso_hostclock=on)
	[ "$target" = uml ] || vec+=(uml_pin=1 uml_spin=auto)
	[ ! -f "$dir/ext4.img" ] || vec+=("ubd0=$dir/ext4.img")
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
	"$here/freerep.sh" "$dir/freerep" "$dir/uml/boot/pid" 256 30 "$dir/freerep.txt" & frm=$! ;;
esac
case "$target" in
uml) "${run[@]}" env TMPDIR="$dir/tmp" timeout -k 10 "$timeout_s" "$image" mem=1G initrd="$dir/init.cpio.gz" con0=fd:0,fd:1 con=null \
	"${vec[@]}" panic=-1 </dev/null >"$dir/console.log" 2>&1 ;;
uml-smp | uml-smp-bbr3) "${run[@]}" env TMPDIR="$dir/tmp" timeout -k 10 "$timeout_s" "$image" mem=1G ncpus=2 seccomp=on \
	initrd="$dir/init.cpio.gz" con0=fd:0,fd:1 con=null "${vec[@]}" panic=-1 </dev/null >"$dir/console.log" 2>&1 ;;
*) timeout "$timeout_s" "${qemu[@]}" -m "$mem" -smp 2 -nographic -no-reboot \
	-kernel "$image" -initrd "$dir/init.cpio.gz" \
	-append "console=$console panic=-1 mitigations=off" </dev/null >"$dir/console.log" 2>&1 ;;
esac
rc=$?
secs=$(( $(date +%s) - t0 ))
[ -z "${peer:-}" ] || kill "$peer" 2>/dev/null
[ -z "${mon:-}" ] || { kill "$mon" 2>/dev/null; wait "$mon" 2>/dev/null; }
[ -z "${frm:-}" ] || { kill "$frm" 2>/dev/null; wait "$frm" 2>/dev/null; }
# A UML kernel that panics leaves its umid directory.
rm -rf "$dir/uml" "$dir/bess.sock" "$dir/bess-l.sock"
set -e
grep -a 'podos-boot\|PODOS-BOOT' "$dir/console.log" || true
# boot2.log: the console after the last "reboot: Restarting system", the
# boot after the reboot of a UML guest (the whole console for one boot).
# UML prints the choice of its memory file before the kernel banner.
last="$(grep -an 'reboot: Restarting system' "$dir/console.log" | tail -n 1 | cut -d: -f1)"
tail -n +"$((${last:-0} + 1))" "$dir/console.log" >"$dir/boot2.log"
if grep -aq 'PODOS-BOOT-OK' "$dir/console.log" && [ "$rc" = 124 ]; then
	# podvm ends a machine when the guest powers off: the kernel must do it.
	echo "boot check $target: fail: /init passed, but the guest did not power off (qemu stopped by timeout after ${secs} s)" >&2
	exit 1
fi
# A UML kernel reports its user-space mode in one fixed kernel-log line
# (patch linux-7.3.7/0005); podvm reads it from /dev/kmsg.
case "$target" in
uml) mode_line="UML userspace mode: ptrace, ncpus 1" ;;
uml-smp | uml-smp-bbr3)
	case " ${UML_EXTRA:-} " in
	*" seccomp=off "*) mode_line="UML userspace mode: ptrace, ncpus 1" ;;
	*) mode_line="UML userspace mode: seccomp, ncpus 2" ;;
	esac ;;
*) mode_line="" ;;
esac
if [ -n "$mode_line" ] && ! grep -aqF "$mode_line" "$dir/boot2.log"; then
	echo "boot check $target: fail: no kernel-log line \"$mode_line\"" >&2
	exit 1
fi
[ -z "$mode_line" ] || echo "boot check $target: kernel log: $mode_line"
if [ "${target%%-*}" = uml ]; then
	{
		echo "target $target, $(nproc) host CPUs, UML: ${UML_EXTRA:-no extra words}"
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
	echo "boot check $target: tmpdir: kernel log: $(grep -aF "$tmp_expect" "$dir/boot2.log" | head -n 1)"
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
	echo "boot check $target: maplimit: kernel log: $(grep -a 'the host refused a mapping' "$dir/console.log" | sed 's/^.*UML: //' | head -n 1 || true)"
fi
if [ "${target%%-*}" = uml ]; then
	# freerep: the drop of the allocated size of the memory file.
	read -r _ a < <(grep '^touched ' "$dir/freerep.txt") || a=""
	read -r _ b ms < <(grep '^freed ' "$dir/freerep.txt") || b=""
	if ! grep -aq 'podos-boot: freerep' "$dir/console.log"; then :
	elif [ -z "$a" ] || [ -z "$b" ]; then
		echo "boot check $target: fail: freerep: no result: $(grep '^error' "$dir/freerep.txt" | tr '\n' ' ')" >&2
		exit 1
	else
		off=0; case " ${UML_EXTRA:-} " in *" uml_free_report=0 "*) off=1 ;; esac
		echo "boot check $target: freerep: memory file $((a >> 20)) MiB after the touch of 256 MiB, $((b >> 20)) MiB ${ms} ms after the free$([ "$off" = 0 ] || echo " (uml_free_report=0)")"
		if { [ "$off" = 0 ] && [ $((a - b)) -lt $((192 << 20)) ]; } || { [ "$off" = 1 ] && [ $((a - b)) -ge $((64 << 20)) ]; }; then
			echo "boot check $target: fail: freerep: the memory file shrank by $(((a - b) >> 20)) MiB" >&2
			exit 1
		fi
	fi
	# A stub that holds an FD other than 0 (the socket) in each sample
	# holds it between batches. For uml this fails the check (T-061);
	# uml-smp keeps the physical memory FD on purpose (patch 0016).
	held="$(awk '{ n[$2]++; for (i = 3; i <= NF; i++) if ($i !~ /^0:/) h[$2 " " $i]++ }
		END { for (k in h) { split(k, a, " "); if (h[k] == n[a[1]] && n[a[1]] == 3) print "stub " a[1] " FD " a[2] } }' "$dir/stubfd.txt" | sort)"
	nstub="$(awk '$1 == 1' "$dir/stubfd.txt" | wc -l)"
	echo "boot check $target: stub FDs ($nstub stubs):$(awk '$1 == 1 { $1 = ""; printf " [stub%s]", $0 }' "$dir/stubfd.txt")"
	if [ "$target" = uml ] && { [ "$nstub" = 0 ] || [ -n "$held" ]; }; then
		echo "boot check $target: fail: a stub process holds an FD of the kernel between batches, or no stub found: ${held:-no stub}" >&2
		exit 1
	fi
	# Each stub runs under a seccomp filter (Seccomp: 2): in seccomp
	# mode the filter of the hand-off, in ptrace mode the filter of patch
	# 0026 (T-062), which kills the stub on an escaped host call.
	nofilter="$(awk '$3 != 2 { print "stub " $2 " Seccomp: " ($3 == "" ? "none" : $3) }' "$dir/stubsec.txt" | sort -u)"
	echo "boot check $target: stub seccomp: $(awk '{ print $3 }' "$dir/stubsec.txt" | sort | uniq -c | awk '{ printf "%s%s x%s", s, $2, $1; s = ", " }')"
	if [ "$target" = uml ] && [ -n "$nofilter" ]; then
		echo "boot check $target: fail: a stub runs without a seccomp filter: $nofilter" >&2
		exit 1
	fi
	uml_maps_check
fi
if grep -aq 'PODOS-BOOT-OK' "$dir/console.log"; then
	echo "boot check $target: pass in ${secs} s, from start to power-off (qemu exit $rc)"
	exit 0
fi
echo "boot check $target: fail after ${secs} s (qemu exit $rc); the last console lines:" >&2
tail -n 30 "$dir/console.log" >&2
exit 1
