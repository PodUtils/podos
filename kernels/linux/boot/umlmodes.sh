#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Short boots of a UML target in the modes and on the hosts that the long boot
# of check.sh does not have (sourced; it sets target, image, dir, here and zig).
# shellcheck shell=bash disable=SC2154

# mode_boot NAME SECS "FRONT" "WORDS" LINE...: boot with LINE... in /checks.
# FRONT is a command in front of the kernel (or empty), WORDS go to the kernel.
# Exit 1 with the end of the console when a check fails or the guest hangs.
mode_boot() {
	local n="$1" secs="$2" front="$3" words="$4" d rc s
	shift 4
	d="$dir/mode-$n"
	rm -rf "$d" && mkdir -p "$d/uml" "$d/root"
	cp "$dir/root/init" "$d/root/init"
	printf '%s\n' "$@" >"$d/root/checks"
	(cd "$d/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
	s=$(date +%s)
	set +e
	# shellcheck disable=SC2086 # FRONT and WORDS are lists of words.
	$front timeout -k 10 "$secs" "$image" mem=512M initrd="$d/init.cpio.gz" con0=fd:0,fd:1 con=null \
		uml_dir="$d/uml" umid=mode panic=-1 $words </dev/null >"$d/console.log" 2>&1
	rc=$?
	set -e
	rm -rf "${d:?}/uml" "${d:?}/root"
	grep -a 'podos-boot' "$d/console.log" | sed "s/^/boot check $n: /" || true
	if ! grep -aq 'PODOS-BOOT-OK' "$d/console.log"; then
		echo "boot check $target: fail: $n: exit $rc after $(($(date +%s) - s)) s; the last console lines:" >&2
		tail -n 30 "$d/console.log" >&2
		exit 1
	fi
	echo "boot check $target: $n: pass in $(($(date +%s) - s)) s"
}

# kill_stub PIDFILE: when the guest says that its program runs, wait two
# seconds and end the stub that has used the most CPU time, as the OOM killer
# of the host does.
kill_stub() {
	local uml p
	for _ in $(seq 600); do
		grep -aq 'reap: started' "$1/console.log" 2>/dev/null && break
		sleep 0.1
	done
	sleep 2
	uml="$(cat "$1/uml/mode/pid" 2>/dev/null)" || return 0
	p="$(ps -o pid=,stat= --ppid "$uml" --sort=-time | awk '$2 !~ /^Z/ && !n++ { print $1 }')"
	[ -z "$p" ] || kill -9 "$p"
}

# The memory file of the guest with the uml_dir $1, as a path of /proc.
mem_file() {
	local i
	for i in "/proc/$(cat "$1/mode/pid")/fd/"*; do
		case "$(readlink "$i")" in */vm_file-* | *"/#"* | */memfd:uml-physmem*) echo "$i"; return ;; esac
	done
}

# host_free: um_host_free= (patch 0070) with files in place of those of the host.
# The guest fills its memory with page cache. Then the host gets short, and the
# memory file must shrink:
#   plain, wrapped, minus  MemAvailable, also as lxcfs prints it over the limit of
#                          a container (T-102)
#   high                   memory.high of cgroup v2 in the cgroup above ours
#   v1                     the limit of cgroup v1, a path that is only on the host,
#                          and a level with the number for "no limit"
# Before that nothing may go: cache and slab_reclaimable of a cgroup are free.
host_free() {
	local d="$dir/hostfree" v uml fd a b i avail after
	unshare --map-root-user -m sh -c 'mount --bind /dev/null /proc/meminfo && mount -t tmpfs none /sys/fs/cgroup' 2>/dev/null || {
		[ "${UML_TAP:-}" != require ] || { echo "check.sh: hostfree needs a user namespace that can mount over /proc/meminfo" >&2; exit 1; }
		echo "boot check $target: hostfree: skipped: no user namespace that can mount over /proc/meminfo"
		return 0
	}
	for v in plain wrapped minus high v1; do
		rm -rf "$d" && mkdir -p "$d/cg/box/in" "$d/cg/memory"
		truncate -s 900M "$d/disk.img"
		printf 'MemTotal: 16000000 kB\nMemFree: 9000000 kB\nMemAvailable: 9000000 kB\n' >"$d/meminfo"
		avail=9000000 after=()
		case "$v" in
		plain) avail=102400 ;;
		wrapped) avail=18446744073709551573 ;;
		minus) avail=-43 ;;
		# At memory.high the host ends nobody: a program still gets its memory.
		high) after=("anon 600"); echo 0::/box/in >"$d/cgroup"; echo max | tee "$d/cg/box/memory.max" >"$d/cg/box/in/memory.max"
			echo 3000000000 >"$d/cg/box/memory.high"; echo 2900000000 >"$d/cg/box/memory.current"
			printf 'anon 1\ninactive_file 600000000\nactive_file 500000000\nslab_reclaimable 1500000000\n' >"$d/cg/box/memory.stat" ;;
		v1) printf '5:cpu:/\n4:memory:/docker/0123\n0::/\n' >"$d/cgroup"
			echo 3000000000 >"$d/cg/memory/memory.limit_in_bytes"; echo 2900000000 >"$d/cg/memory/memory.usage_in_bytes"
			printf 'inactive_file 0\ntotal_inactive_file 1400000000\ntotal_active_file 1200000000\n' >"$d/cg/memory/memory.stat"
			mkdir -p "$d/cg/memory/docker" && echo 9223372036854771712 >"$d/cg/memory/docker/memory.limit_in_bytes" ;;
		esac
		[ -e "$d/cgroup" ] || printf '0::/\n' >"$d/cgroup"
		(
			for _ in $(seq 400); do [ -e "$d/cached" ] && break; sleep 0.1; done
			fd="$(mem_file "$dir/mode-hostfree/uml")"
			a="$(stat -L -c %b "$fd")"
			# In place: the kernel has these files as those of its host.
			printf 'MemTotal: 16000000 kB\nMemFree: 1000 kB\nMemAvailable: %s kB\n' "$avail" >"$d/meminfo"
			for i in "$d/cg/box/memory.stat" "$d/cg/memory/memory.stat"; do [ ! -e "$i" ] || echo 'anon 2900000000' >"$i"; done
			b="$a"
			for i in $(seq 100); do
				b="$(stat -L -c %b "$fd")"
				[ $(((a - b) / 2048)) -lt 300 ] || break
				sleep 0.1
			done
			echo "$((a / 2048)) $((b / 2048)) $((i * 100))" >"$d/result"
			: >"$d/end"
		) &
		# The words are those of mode_boot: timeout -k 10 SECS KERNEL... The kernel
		# keeps the process ID of the inner shell, whose cgroup file is replaced.
		cat >"$d/front.sh" <<-X
			t="\$4"; shift 4
			mount --bind "$d/meminfo" /proc/meminfo && mount --bind "$d/cg" /sys/fs/cgroup || exit 9
			exec timeout -k 10 "\$t" sh -c 'mount --bind "$d/cgroup" /proc/\$\$/cgroup && exec "\$@"' sh "\$@"
		X
		mode_boot hostfree 90 "unshare --map-root-user -m sh $d/front.sh" \
			"mem=1G um_host_free=1000 ubd0=$d/disk.img hostfs.hf=$d $1" "hostfree 800 /dev/ubda /hf 60" "${after[@]}"
		wait
		read -r a b i <"$d/result"
		echo "boot check $target: hostfree: $v: the memory file went from $a to $b MiB in $i ms"
		if [ "$a" -lt 700 ] || [ $((a - b)) -lt 300 ]; then
			echo "boot check $target: fail: hostfree: $v: the page cache went back too early, or not at all" >&2
			exit 1
		fi
	done
	rm -rf "$d"
}

# host_free_programs: a reserve that the host does not have ends no program of the
# guest, and a look at the host that fails (no FD
# is free for two seconds) does not switch um_host_free= off.
host_free_programs() {
	local much
	much="$(awk '$1 == "MemAvailable:" { print int($2 / 1024) * 4 }' /proc/meminfo)"
	mode_boot hostfree-program 60 "" "mem=1G um_host_free=$much $1" "idle 2000" "anon 700" "anon 700"
	mkdir -p "$dir/mode-hostfree-deaf" && : >"$dir/mode-hostfree-deaf/console.log"
	(
		for _ in $(seq 200); do grep -aq 'podos-boot: idle' "$dir/mode-hostfree-deaf/console.log" && break; sleep 0.1; done
		uml="$(cat "$dir/mode-hostfree-deaf/uml/mode/pid")" || exit 0
		sleep 1; prlimit --pid "$uml" --nofile=3:4096; sleep 2.5; prlimit --pid "$uml" --nofile=1024:4096
	) &
	mode_boot hostfree-deaf 60 "prlimit --nofile=1024:4096" "mem=1G um_host_free=$much $1" "idle 6000" \
		"file /sys/module/kernel/parameters/um_host_free $much"
	wait
	grep -aq 'the host does not say what it has' "$dir/mode-hostfree-deaf/console.log" ||
		{ echo "boot check $target: fail: hostfree-deaf: no look at the host failed: it tested nothing" >&2; exit 1; }
}

# dead_batch: the host ends a stub in a full batch of host mappings. With one CPU
# nobody else can see the end of it (os_stub_gone(), patch 0061).
dead_batch() {
	local n
	for n in 1 2 3; do
		mkdir -p "$dir/mode-dead-batch" && : >"$dir/mode-dead-batch/console.log"
		(sleep 1; kill_stub "$dir/mode-dead-batch") &
		mode_boot dead-batch 60 "" "$1" "reap 20 batch 600" "threads 2 4"
		wait
	done
}

# dead_start: the host ends new stubs at their start.
dead_start() {
	local n uml end r pp
	mkdir -p "$dir/mode-dead-start" && : >"$dir/mode-dead-start/console.log"
	(
		for _ in $(seq 200); do grep -aq 'forkstorm: started' "$dir/mode-dead-start/console.log" && break; sleep 0.1; done
		uml="$(cat "$dir/mode-dead-start/uml/mode/pid")" || exit 0
		# The process that this host made last, when it is a stub of the guest. No
		# program starts in this loop: a new stub needs less than 1 ms to its first
		# wait. /init lets the stubs of its first children go to the pool before.
		sleep 0.5
		end=$((SECONDS + 7)) r=0
		while [ "$SECONDS" -lt "$end" ] && [ -e "/proc/$uml" ]; do
			read -r _ _ _ _ n </proc/loadavg
			{ read -r _ _ _ pp _ <"/proc/$n/stat"; } 2>/dev/null || continue
			[ "$pp" = "$uml" ] || continue
			! kill -9 "$n" 2>/dev/null || r=$((r + 1))
			[ $((r % 4)) != 0 ] || sleep 0.01
		done
		echo "boot check $target: dead-start: the host ended $r new stubs"
	) &
	mode_boot dead-start 60 "" "$1" "forkstorm 10"
	wait
}

# host_limit: a guest of 1 GiB in a real cgroup with a limit of 800 MiB and no swap
# reads a disk of 900 MiB. The first boot has um_host_free=0: the host must end
# it, else this limit proves nothing. Then with no word about memory it must go on.
host_limit() {
	local d="$dir/hostlimit" rc=0 run
	run="sudo -n systemd-run --scope -q --collect -p MemoryMax=800M -p MemorySwapMax=0 -p OOMPolicy=continue --uid=$(id -u) --gid=$(id -g) env TMPDIR=/dev/shm"
	# shellcheck disable=SC2086 # a list of words
	if [ ! -e /sys/fs/cgroup/cgroup.controllers ] || ! $run true 2>/dev/null; then
		[ "${UML_TAP:-}" != require ] || { echo "check.sh: hostlimit needs cgroup v2, systemd and sudo" >&2; exit 1; }
		echo "boot check $target: hostlimit: skipped: no cgroup v2 with systemd and sudo"
		return 0
	fi
	rm -rf "$d" && mkdir -p "$d"
	truncate -s 900M "$d/disk.img"
	: >"$d/end"
	(mode_boot hostlimit 90 "$run" "mem=1G um_host_free=0 ubd0=$d/disk.img hostfs.hf=$d $1" "hostfree 900 /dev/ubda /hf 5") >"$d/red.log" 2>&1 || rc=$?
	if [ "$rc" = 0 ] || grep -aq 'in the page cache' "$dir/mode-hostlimit/console.log"; then
		echo "boot check $target: fail: hostlimit: the limit did not end a guest with um_host_free=0" >&2
		exit 1
	fi
	echo "boot check $target: hostlimit: with um_host_free=0 the host ends the guest: $(grep -a 'fail: hostlimit' "$d/red.log" | cut -c1-120)"
	mode_boot hostlimit 90 "$run" "mem=1G ubd0=$d/disk.img hostfs.hf=$d $1" "hostfree 900 /dev/ubda /hf 5" "threads 3 4"
	rm -rf "$d"
}

# mode_words: which mode a command line gives. seccomp=never wins over each other
# word, before and after it, with an end of the kernel (0163). Ptrace mode has the
# host clock when seccomp mode has it on this host (0162).
mode_words() {
	local w log="$dir/mode-words.log" rc a b
	for w in "seccomp=never seccomp=on" "seccomp=on seccomp=never" "seccomp=never seccomp=off seccomp=auto" "seccomp=on seccomp=never seccomp=off" "seccomp=never ncpus=2"; do
		rc=0
		# shellcheck disable=SC2086 # $w is a list of words.
		timeout -k 5 20 "$image" mem=128M $w con0=null con=null panic=-1 </dev/null >"$log" 2>&1 || rc=$?
		if [ "$rc" != 1 ] || ! grep -aq '^um: seccomp=never: \|^um: ncpus=2 needs seccomp=on' "$log"; then
			echo "boot check $target: fail: $w: exit $rc, not 1 with one line: $(tail -n 1 "$log" | cut -c1-150)" >&2; exit 1
		fi
	done
	mode_boot words-ptrace 60 "" "seccomp=never seccomp=off" "vdso" "hostvdso 0"
	mode_boot words-seccomp 60 "" "seccomp=off seccomp=on" "vdso" "hostvdso 0"
	a="$(grep -ao 'vDSO clock: .*' "$dir/mode-words-ptrace/console.log" | tr -d '\r')"
	b="$(grep -ao 'vDSO clock: .*' "$dir/mode-words-seccomp/console.log" | tr -d '\r')"
	echo "boot check $target: mode words: seccomp=never ends the kernel beside another mode; ptrace mode: $a"
	[ "$a" = "$b" ] || { echo "boot check $target: fail: seccomp mode: $b" >&2; exit 1; }
}

# mode_checks: all of them. A program with threads whose stub dies ends, and
# its parent gets the status: no thread stays behind a lock (0061, 0072).
mode_checks() {
	local on="${mwords[*]}" us n block
	mode_words
	# ptrace mode: the timer must stop a busy program.
	mode_boot ptrace 90 "" "" trapnr cpuinfo "preempt 3" "threads 5 8" "stackfork 3 3" "threadtrace 3" "threadexec 3" nohostdev
	# 16 threads on 8 CPUs, three times: the stub must also be able to die while
	# one CPU has a queue for it, or waits for it with a lock held (0061, 0077).
	for us in 1 2 3; do
		mkdir -p "$dir/mode-stubkill" && : >"$dir/mode-stubkill/console.log"
		(sleep 1; kill_stub "$dir/mode-stubkill") &
		mode_boot stubkill 120 "" "${on/ncpus=2/ncpus=8 uml_threads=8}" "reap 60 threads 600 16" "threads 2 8"
		wait
	done
	# The kernel sees the end of the stub late, and not while a TLB flush waits for
	# it: without 0077 the guest then stands still for ever.
	if [ "$umode" != ptrace ]; then
		for n in 1 2 3 4; do
			mkdir -p "$dir/mode-late-end" && : >"$dir/mode-late-end/console.log"
			(sleep 1; kill_stub "$dir/mode-late-end") &
			mode_boot late-end 60 "" "seccomp=on ncpus=8 uml_threads=8 uml_threads_test=l:300" "reap 30 flush 600" "threads 2 8"
			wait
		done
	fi
	host_free "$on"
	host_free_programs "$on"
	host_limit "$on"
	dead_batch "${on/ncpus=2/ncpus=1}"
	dead_start "${on/ncpus=2/ncpus=1}"
	# An irq_work waits for no tick of the timer (patch 0075): the start of nbd
	# had 16 such waits of 10 ms.
	mode_boot slow-nbd 60 "" "$on initcall_debug ignore_loglevel log_buf_len=4M" trapnr
	us="$(sed -n 's/.*initcall nbd_init.* after \([0-9]*\) usecs.*/\1/p' "$dir/mode-slow-nbd/console.log")"
	echo "boot check $target: slow-nbd: the devices of nbd start in ${us:-?} us"
	[ "${us:-999999}" -lt 60000 ] || { echo "boot check $target: fail: slow-nbd: an irq_work waits for the timer" >&2; exit 1; }
	# No tmpfs where this user can make a file: the memory goes to a memfd
	# (patch 0065), not to a file on a disk, and the kernel starts.
	if unshare --map-root-user -m mount -t tmpfs -o ro none /dev/shm 2>/dev/null; then
		mkdir -p "$dir/ro"
		printf '#!/bin/sh\nmount -t tmpfs -o ro none /dev/shm && mount -t tmpfs -o ro none /tmp && exec "$@"\n' >"$dir/ro/front.sh"
		mode_boot memfd 90 "unshare --map-root-user -m env TMPDIR=/dev/shm sh $dir/ro/front.sh" "$on" "threads 3 4"
		grep -aq 'The memory file is a memfd' "$dir/mode-memfd/console.log" ||
			{ echo "boot check $target: fail: memfd: the memory file is no memfd" >&2; exit 1; }
		# The same with a tmpfs that TMPDIR names and that cannot hold the memory.
		for n in noexec size=64M; do
			printf '#!/bin/sh\nmount -t tmpfs -o %s none /dev/shm && mount -t tmpfs -o %s none /tmp && exec "$@"\n' "$n" "$n" >"$dir/ro/front.sh"
			mode_boot "memfd-${n%%=*}" 90 "unshare --map-root-user -m env TMPDIR=/dev/shm sh $dir/ro/front.sh" "$on" "threads 2 4"
			grep -aq 'The memory file is a memfd' "$dir/mode-memfd-${n%%=*}/console.log" ||
				{ echo "boot check $target: fail: memfd: $n: the memory file is no memfd" >&2; exit 1; }
		done
	elif [ "${UML_TAP:-}" = require ]; then
		echo "check.sh: memfd needs a user namespace that can mount" >&2; exit 1
	else
		echo "boot check $target: memfd: skipped: no user namespace that can mount"
	fi
	# A fork that the host refuses (T-150): the limit counts the tasks of the
	# user, and root has none. The guest must not know the limit here: else its own
	# kernel refuses first (patch 0131).
	if [ "$(id -u)" = 0 ]; then
		echo "boot check $target: few-tasks: skipped: root has no limit of tasks"
	else
		mode_boot few-tasks 120 "prlimit --nproc=$(($(ps -L --no-headers -u "$(id -u)" | wc -l) + 60))" "$on sysctl.kernel.threads-max=5000" "forklimit 5" "threads 3 4"
	fi
	# Swap and huge pages under a limit with one CPU (T-215, patch 0165).
	truncate -s 256M "$dir/swap1.img"
	mode_boot swap-one-cpu 200 "" "${on/ncpus=2/ncpus=1} mem=1G ubd0=$dir/swap1.img" "swapthp /dev/ubda 192 64" "swapthp /dev/ubda 192 64" "swapthp /dev/ubda 192 64"
	rm -f "$dir/swap1.img"
	[ "$umode" != ptrace ] || return 0
	mode_boot one-cpu 90 "" "seccomp=on ncpus=1" trapnr cpuinfo "preempt 3" "threads 5 8" nohostdev
	# The stub has no FD above 3 without hostdev= (a host with ulimit -n 256).
	mode_boot few-files 60 "prlimit --nofile=256" "$on uml_threads=2" "threads 3 8"
	# The host refuses a change of the mappings, or ends the stub, at the moment
	# when a program gets its second or third host thread (uml_threads_test=): no
	# page of before may stay, nobody may wait for ever, and init goes on.
	mode_boot refused-2 120 "" "seccomp=on ncpus=4 uml_threads=4 uml_threads_test=r:1" "newthread 40" "threads 5 8"
	mode_boot refused-3 120 "" "seccomp=on ncpus=4 uml_threads=4 uml_threads_test=r:2" "threads 5 8"
	mode_boot dying-stub 120 "" "seccomp=on ncpus=4 uml_threads=4 uml_threads_test=d:1" "newthread 10" "reap 30 threads 5 8"
	mode_boot hostdev 120 "" "$on hostdev=/dev/zero:podos-zero,/dev/urandom:podos-random" "hostdev 1" "hostdev 8" hostdevpin "hostdevsig 3"
	mode_boot hostdev-fd 60 "" "$on hostdev=/dev/ptmx:podos-ptmx" hostdevfd "threads 2 4"
	mode_boot hostdev-threads 120 "" "seccomp=on ncpus=4 uml_threads=4 hostdev=/dev/zero:podos-zero,/dev/urandom:podos-random" "hostdev 8" "threads 5 8"
	# An ioctl() of the host that waits, on one CPU and beside another thread. The
	# device is a terminal: its number is one of the guest's own terminals.
	for words in "ncpus=1" "ncpus=2 uml_threads=2"; do
		rm -rf "$dir/mode-hostdev-wait"
		python3 -I "$here/waitdev.py" "$dir/mode-hostdev-wait/console.log" "let it end" >"$dir/waitdev.txt" &
		dev=$! && sleep 1
		mode_boot hostdev-wait 60 "" "seccomp=on $words hostdev=$(cat "$dir/waitdev.txt"):podos-waits" "hostdevwait ${words##*=}"
		kill "$dev" 2>/dev/null || true
	done
	# A block device and the memory of the host are refused, and a word that is
	# no device does not stop the boot.
	block="$(find /dev -maxdepth 1 -type b | sed -n 1p)"
	[ -n "$block" ] || echo "boot check $target: hostdev-refused: a block device: skipped: the host has none in /dev"
	mode_boot hostdev-refused 60 "" "$on hostdev=/dev/mem:podos-mem,/etc/passwd:podos-zero,/dev/nothing${block:+,$block:podos-block}" nohostdev
	[ "$(grep -ac 'is no character device of the host\|is the memory of the host' "$dir/mode-hostdev-refused/console.log")" = $((3 + (${#block} > 0))) ] ||
		{ echo "boot check $target: fail: hostdev-refused: the kernel log does not name each refused device" >&2; exit 1; }
}
