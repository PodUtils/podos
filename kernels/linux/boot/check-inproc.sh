#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Boot check of uml-inproc (T-095): check.sh starts it for this target, with
# the same arguments, and the same static /init reads the list of checks.
# The kernel runs as an ordinary process, with no capability when the caller
# is root.
#
#   kernels/linux/boot/check-inproc.sh uml-inproc IMAGE WORKDIR ZIG
#
# The checks: the file systems, the network (bess), the tuning, the vDSO
# clocks, the memory tests that each found a fault of this kernel (inproc.c,
# unmap2.c, tlbsmp.c, filemap.c), the rewritten system calls (textpatch.c), a file system that the guest writes and the host
# checks, the bench, the power-off, and stops of all its processes. UML_EXTRA adds words to the command
# line. BOOT_TIMEOUT (default 300) is in seconds.
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
[ $# -eq 4 ] || { echo "usage: $0 uml-inproc IMAGE WORKDIR ZIG" >&2; exit 64; }
target="$1" image="$(realpath "$2")" dir="$3/$1" zig="$4"
here="$(cd "$(dirname "$0")" && pwd)"
timeout_s="${BOOT_TIMEOUT:-300}"
# The parts that it shares with check.sh ask for the mode of the stub.
# shellcheck disable=SC2034 # umlsig.sh reads it.
umode=inproc
fail() { echo "boot check $target: fail: $*" >&2; exit 1; }
[ -f "$image" ] || fail "no image $image"

rm -rf "${dir:?}" && mkdir -p "$dir/root" "$dir/run" "$dir/tmp"
dir="$(realpath "$dir")"
. "$here/initsrc.sh"
# shellcheck disable=SC2154 # initsrc.sh sets init_src.
"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/root/init" "${init_src[@]}"
READELF="${READELF:-$(dirname "$zig")/../llvm/bin/llvm-readelf}" "$here/../../../scripts/check-static.sh" "$dir/root/init" >/dev/null
printf '%s\n' "fs ext4" "fs overlay" "fs squashfs" "fs erofs" "fs tmpfs" "fs fuse" "fs cgroup2" "fs hostfs" "fs xfs" "fs btrfs" \
	"net vec0 10.53.0.2/24 10.53.0.1" "vecnet vec0 10.53.0.1" "cpu 300" "file /proc/sys/net/ipv4/tcp_congestion_control bbr" \
	"file /sys/module/apparmor/parameters/enabled Y" "noarg uml_" "vdso" "fusemap" "guestpages 8" "cowprot 5" "unmap2 5" "refill 10" "upper 5" "low 5" growmap around remote "chunk 10" \
	"tlbsmp ${UML_TLBSMP_S:-10}" "xt6" "nat" trapnr cpuinfo netdevs "forkcow 250 8" "bench 300" "badframe" "sigbus" "segbase" gsinsn fpregs "nxjump" "nxjump limit" "bigrange" populate "oddflags 6" "stacks" "textpatch" "swapped" swapwin moveback smaps "badbuf /" >"$dir/root/checks"
PATH="$PATH:/usr/sbin:/sbin"
if command -v mkfs.ext4 >/dev/null && command -v e2fsck >/dev/null; then
	truncate -s 64M "$dir/ext4.img"
	mkfs.ext4 -q -F -O metadata_csum -E lazy_itable_init=0,lazy_journal_init=0 "$dir/ext4.img"
	sed -i 's|^bench |remote /dev/ubda\next4rw /dev/ubda 2000\nbench |' "$dir/root/checks"
	disk=("ubd0=$dir/ext4.img")
else
	disk=()
	echo "boot check $target: ext4rw: skipped: no mkfs.ext4 or e2fsck on the host"
fi
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/init.cpio.gz"
cp "$image" "$dir/linux" && chmod 755 "$dir/linux"

as=()
if [ "$(id -u)" = 0 ] && setpriv --reuid 1000 true 2>/dev/null; then
	chmod 755 "$3" "$dir" && chown -R 1000:1000 "$dir"
	as=(setpriv --reuid 1000 --regid 1000 --clear-groups --inh-caps=-all --bounding-set=-all --no-new-privs)
fi
# The state of a running machine can move only with the map of the changed
# parts of its disk (ubd.dirty=, patch 0049; vm/STATE.md).
[ "${#disk[@]}" = 0 ] || disk+=("ubd.dirty=$dir/run/dirty")
"${as[@]}" python3 -I "$here/uml-net.py" bess "$dir/bess.sock" 10.53.0.1 "$timeout_s" 2>"$dir/peer.log" &
peer=$!
for _ in $(seq 50); do [ -S "$dir/bess.sock" ] && break; sleep 0.1; done
# The faults of this kernel depend on the host: name it.
rseq="$(python3 -I -c 'import struct; d = open("/proc/self/auxv", "rb").read(); print(dict(struct.iter_unpack("QQ", d)).get(27, 0))')"
echo "boot check $target: host $(uname -r), rseq size $rseq, randomize_va_space $(cat /proc/sys/kernel/randomize_va_space), personality $(setarch -R true 2>/dev/null && echo allowed || echo refused), uid $(id -u), $(nproc) CPUs of $(sed -n 's/^model name[^:]*: //p' /proc/cpuinfo | sed -n 1p)"
t0=$SECONDS rc=0
# shellcheck disable=SC2086 # UML_EXTRA is a list of words.
"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 "$timeout_s" "$dir/linux" mem=1G ncpus=2 \
	"${disk[@]}" initrd="$dir/init.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=boot \
	"vec0:transport=bess,dst=$dir/bess.sock,src=$dir/bess-l.sock" ${UML_EXTRA:-} panic=-1 </dev/null >"$dir/console.log" 2>&1 || rc=$?
kill "$peer" 2>/dev/null || true
grep -a 'podos-boot\|PODOS-BOOT' "$dir/console.log" || true
mode="UML userspace mode: in the kernel's process, ncpus 2"
if ! grep -aq 'PODOS-BOOT-OK' "$dir/console.log" || [ "$rc" != 0 ]; then
	tail -n 25 "$dir/console.log" | cut -c1-200 >&2
	fail "exit $rc after $((SECONDS - t0)) s"
fi
grep -aqF "$mode" "$dir/console.log" || fail "no kernel-log line \"$mode\""
. "$here/klog.sh"
if kernel_faults "$dir/console.log" >&2; then fail "a fault in the kernel log"; fi
if [ "${#disk[@]}" -gt 0 ]; then
	e2fsck -fn "$dir/ext4.img" >"$dir/e2fsck.txt" 2>&1 || { cat "$dir/e2fsck.txt" >&2; fail "e2fsck finds faults in the ext4 that the guest wrote"; }
	echo "boot check $target: ext4rw: e2fsck of the host finds no fault"
	[ -s "$dir/run/dirty" ] && grep -aq 'ubd.dirty: 64 parts of 1 MiB' "$dir/console.log" || fail "no map of ubd.dirty= (patch 0049): vm-state cannot save"
	echo "boot check $target: ubd.dirty: the map has 64 parts"
fi
# hugezap (T-168): a huge page of a memfd is not mapped any more after it was
# freed. A boot of its own: the fault needs more CPUs than 2 to show each time.
echo "hugezap 15" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/hugezap.cpio.gz"
log="$dir/hugezap.log" rc=0
"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 120 "$dir/linux" mem=1G ncpus=4 \
	initrd="$dir/hugezap.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=hugezap panic=-1 </dev/null >"$log" 2>&1 || rc=$?
if [ "$rc" != 0 ] || ! grep -aq 'PODOS-BOOT-OK' "$log" || grep -aq 'BUG:' "$log"; then
	grep -a 'hugezap:\|BUG:\|not syncing' "$log" | sed -n 1,12p | cut -c1-150 >&2
	fail "hugezap: exit $rc"
fi
echo "boot check $target: $(grep -a -m1 'hugezap:' "$log" | sed 's/.*hugezap:/hugezap:/')"
# stopgo (T-095): all processes of the guest stop and go on, many times, as
# for a save of vm-state or in a container that its host freezes. A fault here
# ended the machine, or wrote numbers of the host into a page of the guest. It
# depends on where the break of the program lies: so one boot where the kernel
# switches off the random addresses of the host, and one where the host refuses.
"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/noperso" "$here/noperso.c" && chmod 755 "$dir/noperso"
cp "$here/rseq-look.py" "$dir/" && chmod 644 "$dir/rseq-look.py"
printf '%s\n' vdso "fill 7" "guestpages 4" "cowprot 4" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/stopgo.cpio.gz"
for how in env "$dir/noperso"; do
	log="$dir/stopgo-${how##*/}.log" rc=0 n=0
	"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 120 "$how" "$dir/linux" mem=1G ncpus=2 \
		initrd="$dir/stopgo.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=stopgo panic=-1 </dev/null >"$log" 2>&1 &
	k=$! look=""
	sleep 2
	# GLIBC_TUNABLES is not set here on purpose: the kernel itself must give
	# the area of each thread back to the host (vm/README.md, "Use").
	if [ "${how##*/}" = env ] && kill -0 "$k" 2>/dev/null; then
		r=0 ask=("${as[@]}" python3 -I "$dir/rseq-look.py" "$dir/linux")
		look="$("${ask[@]}")" || r=$?
		# The host can keep ptrace for root (Ubuntu: yama).
		if [ "$r" = 2 ] && sudo -n true 2>/dev/null; then r=0 && look="$(sudo -n "${ask[@]}")" || r=$?; fi
		case $r in
		0) echo "boot check $target: rseq: $look" ;;
		2) echo "boot check $target: rseq: skipped: the host lets nobody ask (kernel.yama.ptrace_scope)" ;;
		*) pkill -KILL -f "^$dir/linux " || true; fail "rseq: $look" ;;
		esac
	fi
	while sleep 0.15 && kill -0 "$k" 2>/dev/null; do
		pkill -STOP -f "^$dir/linux " && n=$((n + 1)) || true
		sleep 0.03
		pkill -CONT -f "^$dir/linux " || true
	done
	wait "$k" || rc=$?
	if [ "$rc" != 0 ] || ! grep -aq 'PODOS-BOOT-OK' "$log"; then
		tail -n 12 "$log" | cut -c1-200 >&2
		fail "stopgo (${how##*/}): exit $rc after $n stops"
	fi
	echo "boot check $target: stopgo (${how##*/}): $n stops, the checks pass"
done
# aged (T-095): all that the machine takes from the host fits into its mem=,
# also when its free memory is in pieces that are not given back one by one.
# More than that, and a small host ends programs of the guest. The limit is mem=
# and a sixteenth: the kernel of each process and what is on its way.
if [ "${#disk[@]}" -gt 0 ]; then
	truncate -s 1200M "$dir/aged.img"
	mkfs.ext4 -q -F -E lazy_itable_init=0,lazy_journal_init=0 "$dir/aged.img"
	[ "${#as[@]}" = 0 ] || chown 1000:1000 "$dir/aged.img"
	cp "$here/host-memory.py" "$dir/" && chmod 644 "$dir/host-memory.py"
	echo "aged /dev/ubda 330 440" >"$dir/root/checks"
	(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/aged.cpio.gz"
	log="$dir/aged.log" rc=0 r=0
	"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 180 "$dir/linux" mem=1G ncpus=2 "ubd0=$dir/aged.img" \
		initrd="$dir/aged.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=aged panic=-1 </dev/null >"$log" 2>&1 &
	k=$!
	sleep 1
	took="$("${as[@]}" python3 -I "$dir/host-memory.py" "$dir/linux" 1088)" || r=$?
	wait "$k" || rc=$?
	if [ "$rc" != 0 ] || ! grep -aq 'PODOS-BOOT-OK' "$log"; then
		tail -n 12 "$log" | cut -c1-200 >&2
		fail "aged: exit $rc"
	fi
	[ "$r" = 0 ] || fail "aged: mem=1G, and the machine took more from the host: $took"
	echo "boot check $target: aged: mem=1G, $took"
	rm -f "$dir/aged.img"
fi
# stale5 (GitHub #84, T-341): at vm.max_map_count the host refuses to split a mapping. No old
# private memory shows through a file after that, and mprotect() says what it has done.
maplim="$(cat /proc/sys/vm/max_map_count 2>/dev/null || echo 0)"
if [ "${#disk[@]}" -gt 0 ] && [ "$maplim" -gt 0 ] && [ "$maplim" -le 80000 ]; then
	truncate -s 600M "$dir/stale5.img"
	mkfs.ext4 -q -F -E lazy_itable_init=0,lazy_journal_init=0 "$dir/stale5.img"
	[ "${#as[@]}" = 0 ] || chown 1000:1000 "$dir/stale5.img"
	echo "stale5 /dev/ubda" >"$dir/root/checks"
	(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/stale5.cpio.gz"
	log="$dir/stale5.log" rc=0
	"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 180 "$dir/linux" mem=2G ncpus=2 "ubd0=$dir/stale5.img" \
		initrd="$dir/stale5.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=stale5 panic=-1 </dev/null >"$log" 2>&1 || rc=$?
	if [ "$rc" != 0 ] || ! grep -aq 'PODOS-BOOT-OK' "$log"; then
		grep -a 'stale5\|BUG:\|not syncing' "$log" | tail -n 15 | cut -c1-200 >&2
		fail "stale5: exit $rc"
	fi
	# The program that ended must have ended for this, and not for want of memory.
	! grep -aq 'stale5\[hardlimit\]: pass (signal' "$log" || grep -aq '^um: .*the host refuses a change of a mapping' "$log" ||
		fail "stale5: hardlimit ended, and the kernel does not say why"
	grep -a 'podos-boot: stale5' "$log" | sed "s/^podos-boot/boot check $target/"
	rm -f "$dir/stale5.img"
elif [ "${#disk[@]}" -gt 0 ]; then
	echo "boot check $target: stale5: skipped: vm.max_map_count of the host is $maplim, and the check needs at most 80000"
fi
# short (T-095): the host has too little memory left all the time, because
# somebody else has it (um.host_low: from how little on the host counts as short).
# A guest that has little loses nobody, and one that has ended a large program goes
# on: its guard once ended every program, and then the machine.
printf '%s\n' "takes 100 6 live" "takes 750 1 any" "takes 100 4 live" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/short.cpio.gz"
log="$dir/short.log" rc=0
"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 120 "$dir/linux" mem=1G ncpus=2 um.host_low=1000000 \
	initrd="$dir/short.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=short panic=-1 </dev/null >"$log" 2>&1 || rc=$?
if [ "$rc" != 0 ] || ! grep -aq 'PODOS-BOOT-OK' "$log"; then
	grep -a 'takes:\|Killed process\|not syncing' "$log" | tail -n 12 | cut -c1-150 >&2
	fail "short: exit $rc"
fi
echo "boot check $target: short: $(grep -a 'takes:' "$log" | sed 's/.*takes: //' | paste -sd';' | sed 's/;/; /g')"
# The kernel log of each boot so far, not only of the first one.
if kernel_faults "$dir"/{console,hugezap,stopgo-*,aged,short}.log >&2; then fail "a fault in the kernel log"; fi
# refused (T-158): on a host that refuses what this kernel needs, it says so in
# one line and ends with 14 or 15 (kernels/HOSTS.md). Once it hung, or ended with a signal.
"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/refuse" "$here/refuse.c" && chmod 755 "$dir/refuse"
# With no memfd the kernel takes a tmpfs, for example /dev/shm, and runs. So for memfd
# uml_tmpdir= names a directory that cannot hold the file of 1 EiB for the programs.
whats=(memfd:1 wx:13 threads:11 processes:11 sud:22 waitid:22)
if truncate -s 1E "$dir/run/large" 2>/dev/null; then
	whats=("${whats[@]:1}")
	echo "boot check $target: refused: memfd: skipped: a file of 1 EiB fits into $dir/run (tmpfs or xfs)"
fi
rm -f "$dir/run/large"
for what in "${whats[@]}"; do
	log="$dir/refused.log" rc=0 more=()
	[ "$what" != memfd:1 ] || more=("uml_tmpdir=$dir/run")
	"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/run" timeout -k 5 20 "$dir/refuse" "$what" "$dir/linux" mem=512M ncpus=2 \
		initrd="$dir/short.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=refused panic=-1 "${more[@]}" </dev/null >"$log" 2>&1 || rc=$?
	{ [ "$rc" = 14 ] || [ "$rc" = 15 ]; } && [ "$(grep -ac '^um: host: ' "$log")" = 1 ] || { tail -n 5 "$log" | cut -c1-200 >&2; fail "refused $what: exit $rc"; }
done
echo "boot check $target: refused: ${whats[*]%%:*}: one line, exit 14 or 15 for each"
# panicked (T-103): the first process ends with 11, and no other one stays.
printf '%s\n' "panic" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/panic.cpio.gz"
log="$dir/panic.log" rc=0
"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 5 60 "$dir/linux" mem=512M ncpus=2 \
	initrd="$dir/panic.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=panic panic=-1 </dev/null >"$log" 2>&1 || rc=$?
sleep 0.5
[ "$rc" = 11 ] || fail "panicked: exit $rc, not 11"
! pgrep -f "^$dir/linux " >/dev/null || fail "panicked: a process of the guest is left"
echo "boot check $target: panicked: exit 11, no process is left"
# both (T-195): one CPU powers off, so many microseconds later another one
# panics, and nobody reads stderr for 3 s. The kernel ends by itself, with 0 or 11.
cp "$here/slowerr.py" "$dir/" && chmod 644 "$dir/slowerr.py"
for us in 0 700 3000 9000; do
	printf '%s\n' "sigload both:$us" >"$dir/root/checks"
	(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/both.cpio.gz"
	if ! o="$("${as[@]}" env HOME="$dir/run" TMPDIR="$dir/tmp" python3 -I "$dir/slowerr.py" --both "$dir/run/both.log" "$dir/linux" mem=128M ncpus=2 \
		initrd="$dir/both.cpio.gz" con0=null,fd:1 con=null uml_dir="$dir/run" umid=both panic=-1)"; then
		pkill -KILL -f "^$dir/linux " || true
		tail -n 12 "$dir/run/both.log" | cut -c1-200 >&2
		fail "both ($us us): ${o% *}"
	fi
	! pgrep -f "^$dir/linux " >/dev/null || fail "both ($us us): a process of the guest is left"
done
echo "boot check $target: both: 4 power-offs with a panic on the other CPU: each ended by itself"
# standstill (T-208): a guest CPU that spins for ever with interrupts off. The
# kernel says in which function it is, and ends with 13. Once the machine stood
# still with no word until somebody ended it.
printf '%s\n' "standstill" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/standstill.cpio.gz"
log="$dir/standstill.log" rc=0
"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 5 60 "$dir/linux" mem=512M ncpus=2 um.stuck_end=12 \
	initrd="$dir/standstill.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=standstill panic=-1 </dev/null >"$log" 2>&1 || rc=$?
sleep 0.5
if [ "$rc" != 13 ] || ! grep -aq '^um:   um_stand_still+' "$log"; then
	grep -a '^um:' "$log" | tail -n 12 | cut -c1-200 >&2
	fail "standstill: exit $rc, not 13 with the name of the function"
fi
! pgrep -f "^$dir/linux " >/dev/null || fail "standstill: a process of the guest is left"
echo "boot check $target: standstill: exit 13, and the kernel names the function"
# stophandoff (T-208): the host stops the process that a guest CPU leaves, in the
# middle of the hand-over, for 30 s: before that one has woken the next (1), and
# before it has given back its claim (2). The host holds up the CPU, and not the
# guest: it lives, although um.stuck_end is 12. Once the watcher ended it.
for where in 1 2; do
	printf '%s\n' "stophandoff 34 $where" >"$dir/root/checks"
	(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/stophandoff.cpio.gz"
	log="$dir/stophandoff.log"
	"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 5 120 "$dir/linux" mem=512M ncpus=2 um.stuck_end=12 \
		initrd="$dir/stophandoff.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=stophandoff panic=-1 </dev/null >"$log" 2>&1 &
	k=$! stopped="" rc=0
	for _ in $(seq 300); do
		for p in $(pgrep -f "^$dir/linux "); do
			[[ "$(sed 's/.*) //' "/proc/$p/stat" 2>/dev/null)" != T* ]] || stopped="$p"
		done
		[ -z "$stopped" ] || break
		sleep 0.1
	done
	if [ -n "$stopped" ]; then
		sleep 30
		"${as[@]}" kill -CONT "$stopped" 2>/dev/null || true
	fi
	wait "$k" || rc=$?
	said="$(grep -a -m1 'podos-boot: stophandoff: ' "$log" | sed 's/.*stophandoff: //' || true)"
	if [ "$rc" != 0 ] || ! grep -aq 'PODOS-BOOT-OK' "$log"; then
		grep -a '^um:' "$log" | sed -n 1,12p | cut -c1-200 >&2
		fail "stophandoff $where: exit $rc, stopped process ${stopped:-none}: ${said:-no answer}"
	fi
	# The stop hits the next process that a guest CPU leaves: that can be either of the two.
	# One that waits for its turn takes interrupts: the watcher looks at the claim then (T-334).
	grep -aq '^um: the host holds up guest CPU [01]' "$log" || fail "stophandoff $where: the kernel does not say that the host holds up a guest CPU"
	echo "boot check $target: stophandoff: $said, and the guest lives"
done
# lostclaim (T-334): the kernel loses the claims of one program, which waits for its
# turn for ever. kill -9 ends it from the home process (1), and the kernel ends with 13 (0).
for kills in 1 0; do
	printf '%s\n' "lostclaim $kills" >"$dir/root/checks"
	(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/lostclaim.cpio.gz"
	log="$dir/lostclaim$kills.log" rc=0
	"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 5 90 "$dir/linux" mem=512M ncpus=2 um.stuck_end=12 \
		initrd="$dir/lostclaim.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=lostclaim panic=-1 </dev/null >"$log" 2>&1 || rc=$?
	want=0 word=PODOS-BOOT-OK
	[ "$kills" = 1 ] || want=13 word='keeps its claim for'
	if [ "$rc" != "$want" ] || ! grep -aq "$word" "$log"; then
		grep -a '^um:' "$log" | tail -n 12 | cut -c1-200 >&2
		fail "lostclaim $kills: exit $rc, not $want with \"$word\""
	fi
	echo "boot check $target: lostclaim $kills: exit $rc"
done
# turns (T-099, T-209): the host makes no more threads and processes, all the time
# or each 20 ms anew. The guest CPUs take turns in the process of a program then, and
# each thread of each program goes on. Once the guest stood still, or ended. With the
# limit that goes and comes, one program shows a lost thread block the best (3 of 12
# boots of the old kernel).
cp "$here/limit-procs.py" "$dir/" && chmod 644 "$dir/limit-procs.py"
# "pair": who spins in the kernel for the owner of a mutex must not keep the thread that
# this owner waits for. Both threads have some 160 gaps of more than 50 ms in 8 s when
# he does. A busy host makes up to 90 too, so one of three boots with 60 at most is enough.
gaps=""
for how in "" blink pair pair pair; do
	[ "$how" != pair ] || [ "${gaps:-61}" -gt 60 ] || continue
	word="" n=4
	case "$how" in
	blink) echo "turns 1 8 10 blink" >"$dir/root/checks" && word=blink ;;
	pair) echo "turns 1 2 8" >"$dir/root/checks" && n=2 ;;
	*) echo "turns 12 8 10" >"$dir/root/checks" ;;
	esac
	(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/turns.cpio.gz"
	log="$dir/turns$how.log" rc=0
	: >"$log" && { [ "${#as[@]}" = 0 ] || chown 1000:1000 "$log"; }
	# shellcheck disable=SC2086 # no word, or one
	"${as[@]}" python3 -I "$dir/limit-procs.py" "$log" "$dir/linux" $word &
	k=$!
	"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 5 120 "$dir/linux" mem=1G "ncpus=$n" um.stuck_end=30 \
		initrd="$dir/turns.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=turns panic=-1 </dev/null >"$log" 2>&1 || rc=$?
	wait "$k" || fail "turns: the host could not set its limit"
	said="$(grep -a -m1 'podos-boot: turns: [0-9]' "$log" | sed 's/.*turns: //' || true)"
	if [ "$rc" != 0 ] || ! grep -aq 'PODOS-BOOT-OK' "$log"; then
		grep -a '^um:\|turns:' "$log" | tail -n 12 | cut -c1-200 >&2
		fail "turns $how: exit $rc: ${said:-no answer}"
	fi
	grep -aq '^um: the host refuses one more' "$log" || fail "turns $how: the host refused nothing: does the guest run as root?"
	if kernel_faults "$log" >&2; then fail "turns $how: a fault in the kernel log"; fi
	echo "boot check $target: turns${how:+ ($how)}: $said"
	[ "$how" != pair ] || gaps="$(sed -n 's/.* \([0-9]*\) gaps of .*/\1/p' <<<"$said")"
done
[ "${gaps:-61}" -le 60 ] || fail "turns (pair): $gaps gaps of more than 50 ms in the last of three boots: who waits for a mutex keeps the thread of its owner"
# no process left (T-099): the host makes no more processes, and ends those that the guest
# has. The next program then waits for a process that never comes, with interrupts off.
# The kernel ends by itself, with 15 and a last line that names the limit.
echo "turns 2 8 60" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/noproc.cpio.gz"
log="$dir/noproc.log" rc=0
: >"$log" && { [ "${#as[@]}" = 0 ] || chown 1000:1000 "$log"; }
"${as[@]}" python3 -I "$dir/limit-procs.py" "$log" "$dir/linux" kill &
k=$!
"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 5 90 "$dir/linux" mem=512M ncpus=2 um.stuck_end=12 \
	initrd="$dir/noproc.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=noproc panic=-1 </dev/null >"$log" 2>&1 || rc=$?
wait "$k" || fail "no process left: the host could not set its limit"
if [ "$rc" != 15 ] || [[ "$(tail -n 1 "$log" | tr -d '\0')" != 'um: host: processes: '* ]]; then
	grep -a '^um:' "$log" | tail -n 12 | cut -c1-200 >&2
	fail "no process left: exit $rc, not 15 with a line that names the limit"
fi
sleep 0.5
! pgrep -f "^$dir/linux " >/dev/null || fail "no process left: a process of the guest is left"
echo "boot check $target: no process left: exit 15, and the last line names the limit"
# helddisk (T-207): the host makes the writes to the file of a disk wait. The
# programs that write wait, and no guest CPU: each clock goes on. Without that
# the machine stood still as long as the host held the file, up to minutes.
truncate -s 256M "$dir/held.img" && cp "$here/hold-file.py" "$dir/" && chmod 644 "$dir/hold-file.py"
[ "${#as[@]}" = 0 ] || chown 1000:1000 "$dir/held.img"
echo "helddisk /dev/ubda 12" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/helddisk.cpio.gz"
log="$dir/helddisk.log" rc=0
: >"$log"
"${as[@]}" python3 -I "$dir/hold-file.py" "$log" "$dir/held.img" 8 &
k=$!
"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 120 "$dir/linux" mem=512M ncpus=3 "ubd0=$dir/held.img" \
	initrd="$dir/helddisk.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=helddisk panic=-1 </dev/null >"$log" 2>&1 || rc=$?
wait "$k" || fail "helddisk: the program that holds the file did not see the start"
said="$(grep -a -m1 'helddisk: .* writes' "$log" | sed 's/.*helddisk: //' || true)"
[ "$rc" = 0 ] && grep -aq 'PODOS-BOOT-OK' "$log" || fail "helddisk: exit $rc: ${said:-no answer}"
long="$(sed -n 's/.* writes, the longest \([0-9]*\) ms.*/\1/p' <<<"$said")"
if [ "${long:-0}" -lt 1000 ]; then said="$said (this host held no write for a second: it shows nothing)"; fi
echo "boot check $target: helddisk: $said"
rm -f "$dir/held.img"
# diskerror (T-207): the host refuses writes behind the middle of the disk. The
# threads that write are not the CPU that asked: each error must find its request.
truncate -s 64M "$dir/error.img" && cp "$here/limit-file.py" "$dir/" && chmod 644 "$dir/limit-file.py"
[ "${#as[@]}" = 0 ] || chown 1000:1000 "$dir/error.img"
echo "diskerror /dev/ubda" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/diskerror.cpio.gz"
log="$dir/diskerror.log" rc=0
: >"$log"
"${as[@]}" python3 -I "$dir/limit-file.py" "$log" "$dir/linux" $((32 << 20)) &
k=$!
# The host also sends SIGXFSZ for its limit, which a bad disk does not: ignored.
(
	trap '' XFSZ
	exec "${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 120 "$dir/linux" mem=512M ncpus=2 "ubd0=$dir/error.img" \
		initrd="$dir/diskerror.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=diskerror panic=-1 </dev/null >"$log" 2>&1
) || rc=$?
wait "$k" || fail "diskerror: the host could not set its limit"
said="$(grep -a -m1 'diskerror: of 100' "$log" | sed 's/.*diskerror: //' || true)"
[ "$rc" = 0 ] && grep -aq 'PODOS-BOOT-OK' "$log" || fail "diskerror: exit $rc: ${said:-no answer}"
echo "boot check $target: diskerror: $said"
rm -f "$dir/error.img"
# diskfull, batch (T-207): strace is the host that has no room for the first 8
# writes of each thread, and the one that has only each third read in its cache.
if command -v strace >/dev/null; then
	for what in "diskfull pwrite64,pwritev,pwritev2:error=ENOSPC:when=1..8" "batch preadv2:retval=4096:when=3+3"; do
		inject="${what#* }" what="${what%% *}"
		truncate -s 256M "$dir/$what.img"
		[ "${#as[@]}" = 0 ] || chown 1000:1000 "$dir/$what.img"
		echo "$what /dev/ubda" >"$dir/root/checks"
		(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$dir/$what.cpio.gz"
		log="$dir/$what.log" rc=0
		"${as[@]}" env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 10 120 \
			strace -f -qq -o /dev/null -P "$dir/$what.img" -e "trace=${inject%%:*}" -e signal=none -e "inject=$inject" "$dir/linux" mem=512M ncpus=2 "ubd0=$dir/$what.img" \
			initrd="$dir/$what.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" "umid=$what" panic=-1 </dev/null >"$log" 2>&1 || rc=$?
		said="$(grep -a -m1 "podos-boot: $what: " "$log" | sed "s/.*podos-boot: $what: //" || true)"
		[ "$rc" = 0 ] && grep -aq 'PODOS-BOOT-OK' "$log" || fail "$what: exit $rc: ${said:-no answer}"
		echo "boot check $target: $what: $said"
		rm -f "$dir/$what.img"
	done
elif [ "${DISCARD_CALLS:-}" = require ]; then
	fail "DISCARD_CALLS=require, but the host has no strace"
else
	echo "boot check $target: diskfull, batch: skipped: no strace on the host"
fi
# Discards of the disk (discard.sh), hostfs (hostfs.sh, #77), growth (grow.sh),
# what host threads write for the console and hostfs (hostjob.sh, T-207), and
# writes on hostfs while the host changes the file (hostwrite.sh, T-270).
"$here/discard.sh" "$target" "$image" "$dir" "$zig" ncpus=2
"$here/hostfs.sh" "$target" "$image" "$dir" "$zig" ncpus=2
"$here/grow.sh" "$target" "$image" "$dir" "$zig" ncpus=2
"$here/hostjob.sh" "$target" "$image" "$dir" "$zig" ncpus=2
"$here/hostwrite.sh" "$target" "$image" "$dir" "$zig" ncpus=2
"$here/pcpfull.sh" "$target" "$image" "$dir" "$zig" ncpus=4
# The COW file of a disk: three boots, the bitmap, e2fsck.
"$here/cow.sh" "$target" "$image" "$dir" "$zig" ncpus=2
# A parent that blocks all signals, and power-offs by a host signal (T-113).
image="$dir/linux"
. "$here/umlsig.sh"
if [ -z "${UML_EXTRA:-}" ]; then
	blocked_boot ncpus=2
	power_off_boots "${UML_POWEROFFS:-50}" ncpus=2
fi
# No process of the guest outlives its kernel.
sleep 1
! pgrep -f "^$dir/linux " >/dev/null || fail "a process of the guest is left"
{
	echo "target $target, $(nproc) host CPUs, UML: ${UML_EXTRA:-no extra words}"
	grep -a '^podos-bench:' "$dir/console.log" | sed 's/^podos-bench: //'
} >"$dir/bench.txt"
# The facts of the boots for artifact.json (T-085).
"$here/record.sh" "$target" "$image" "$3" "$zig" || exit 1
echo "boot check $target: pass ($((SECONDS - t0)) s)"
