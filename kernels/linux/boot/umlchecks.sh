#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The checks of a UML target, for check.sh (sourced; it sets target, dir, image,
# zig, here and mem, and reads ns and tmp_expect). A check that needs a boot
# of its own goes into umlboots.sh.
# shellcheck shell=bash disable=SC2034,SC2154

# uml_checks: write /checks of the main boot, and make what it needs on the host.
uml_checks() {
	# The checks of a UML guest (init.c, /checks). The reboot comes first,
	# with vec0 up: it must come up again (patch 0011). /reboot is a share.
	mkdir -p "$dir/reboot"
	printf '%s\n' "net vec0 10.53.0.2/24 10.53.0.1" "reboot /reboot" >"$dir/root/checks"
	printf '%s\n' "fs ext4" "fs overlay" "fs squashfs" "fs erofs" "fs tmpfs" "fs fuse" "fs cgroup2" \
		"fs hostfs" "vecnet vec0 10.53.0.1" "cpu 300" \
		"file /sys/module/zswap/parameters/enabled Y" \
		"file /sys/module/zswap/parameters/compressor zstd" \
		"file /sys/module/zswap/parameters/shrinker_enabled Y" \
		"file /proc/sys/net/ipv4/tcp_congestion_control bbr" \
		"file /proc/sys/net/core/default_qdisc fq" "file /sys/kernel/mm/lru_gen/enabled 0x" \
		"file /sys/kernel/mm/transparent_hugepage/enabled [always]" \
		"file /sys/kernel/mm/transparent_hugepage/hugepages-16kB/enabled [inherit]" \
		"file /sys/kernel/mm/transparent_hugepage/hugepages-32kB/enabled [inherit]" \
		"file /sys/kernel/mm/transparent_hugepage/hugepages-64kB/enabled [inherit]" \
		>>"$dir/root/checks"
	# The kernel must take each word of the UML command line that it uses,
	# not give it to init as an argument or a variable (T-076).
	printf '%s\n' "noarg uml_" "noarg vdso_hostclock" "noarg seccomp" >>"$dir/root/checks"
	# userfaultfd (T-083), the IPv6 rules of Docker (T-097): feat.c, nat.c.
	# The base of %gs as on a native kernel: segbase.c. Memory that was
	# given back is gone (T-169): refill.c, refill_upper.c.
	printf '%s\n' "uffd" "xt6" "nat" "segbase" "refill 20" "upper 5" "low 5" >>"$dir/root/checks"
	# tlbsmp (T-067): a TLB flush on one UML CPU must stop the guest code
	# of the same MM on the other CPU before it returns (patch 0037).
	# UML_TLBSMP_S is its time in seconds (default 10).
	# It needs 2 UML CPUs: not with ncpus=1 in UML_EXTRA.
	case "$umode ${UML_EXTRA:-} " in ptrace\ * | *" ncpus=1 "*) ;; *) printf '%s\n' "tlbsmp ${UML_TLBSMP_S:-10}" "unmap2 5" >>"$dir/root/checks" ;; esac
	# The vDSO clocks agree with the system call; then the bench (bench.c)
	# prints the cost of a few operations, about 300 ms each. Its lines go
	# to bench.txt, which build.sh dist keeps as an asset.
	# "idle": /init sleeps while stub_fds lists the FDs of the stub
	# processes (T-061).
	# hostvdso (T-060, T-079): guest code reaches the host vDSO of the
	# stub only for the clock, and no other host page above TASK_SIZE.
	# sigbus (T-080): a SIGBUS of guest code has the fault address of the
	# host (patch 0043; sigbus.c).
	# nxjump, pgtables: two faults of Linux 7.4 (patches 0053 and 0052;
	# nxjump.c).
	# forkframe: a signal beside a fork of another thread (patch 0151).
	# trapnr, cpuinfo: what a program sees of a seccomp trap and of the CPU
	# (patches 0063 and 0064; umlthreads.c).
	printf '%s\n' "vdso" "hostvdso 1" "forksig 1" forkframe "sigbus" "nxjump" "nxjump limit" "pgtables 1000" trapnr cpuinfo netdevs fpregs "idle 1500" "bench 300" "benchthreads 200 4" >>"$dir/root/checks"
	# freerep (T-069): the guest touches and frees 256 MiB; the memory
	# file of the UML process on the host must shrink by 3/4 of it in 30 s
	# (patch 0040; freerep.sh). With uml_free_report=0 it must not.
	rm -rf "$dir/freerep" && mkdir -p "$dir/freerep"
	echo "freerep 256 /freerep 30" >>"$dir/root/checks"
	# T-071 (cover.c, fusemap.c): a FUSE file fault; splits of huge pages; 192 MiB of THP memory under a
	# memory.max of 64 MiB with swap on the second ubd; 64 forks, then
	# the host counts the stubs (cover.sh).
	rm -f "$dir/swap.img" && truncate -s 256M "$dir/swap.img"
	printf '%s\n' "fusemap" "thpsplit" "swapthp /dev/ubdb 192 64" "forkburst 64 1500" >>"$dir/root/checks"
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
		# Up before the reboot too: a tap that stays open is busy after it.
		sed -i '/^reboot /{h;s/.*/net vec1 10.53.1.2\/24 10.53.1.1/;p;g}' "$dir/root/checks"
		echo "net vec1 10.53.1.2/24 10.53.1.1" >>"$dir/root/checks"
	elif [ "${UML_TAP:-}" = require ]; then
		echo "check.sh: UML_TAP=require, but no network namespace with a tap (unshare -n, unshare -rn)" >&2; exit 1
	else
		echo "boot check $target: tap: skipped: no network namespace with a tap (unshare -n, unshare -rn)"
	fi
}

# uml_stub_filter: the seccomp filters of the stubs, in test programs of the host.
uml_stub_filter() {
	# The seccomp filter of the ptrace stub (T-062): a host test program
	# with the filter code of the tree. It must kill remap_file_pages() and
	# a growing mremap(), and must not see a call that PTRACE_SYSEMU traps.
	if [ "$umode" = ptrace ] && [ -n "${STUB_SRC:-}" ]; then
		mkdir -p "$dir/stubfilter"
		awk '/^enum \{$/ { getline n; if (n ~ /SPF_ARCH,/) { on = 1; print; print n; next } }
			on { print } on && f && /^}$/ { exit } /^static __always_inline long ptrace_filter_install/ { f = 1 }' \
			"$STUB_SRC" >"$dir/stubfilter/spf.inc"
		grep -q 'ptrace_filter_install' "$dir/stubfilter/spf.inc" ||
			{ echo "boot check $target: fail: no ptrace_filter_install() in $STUB_SRC (patches 0026, 0161)" >&2; exit 1; }
		"$zig" cc -target x86_64-linux-musl -static -O2 -I"$dir/stubfilter" -DPOPULATE="$([ "$target" = uml ] && echo KILL || echo ALLOW)" \
			-o "$dir/stubfilter/stubfilter" "$here/stubfilter.c"
		if ! timeout 60 "$dir/stubfilter/stubfilter" >"$dir/stubfilter/log.txt" 2>&1; then
			sed 's/^/boot check: /' "$dir/stubfilter/log.txt" >&2
			echo "boot check $target: fail: the seccomp filter of the ptrace stub (stubfilter.c)" >&2
			exit 1
		fi
		echo "boot check $target: stub filter: $(grep -c '^stubfilter: pass' "$dir/stubfilter/log.txt") cases pass (remap_file_pages, mremap growth: killed; PTRACE_SYSEMU: not filtered)"
	elif [ "$umode" = ptrace ]; then
		echo "boot check $target: stub filter: skipped: no STUB_SRC"
	fi
	# The seccomp filter of the seccomp stub (T-068): a host test program
	# with the filter code of the tree. An mmap() or a munmap() from the stub
	# code page must keep below the stub, an mmap() must use FD 3 and
	# MAP_SHARED | MAP_FIXED, and a guest call must be trapped, not killed.
	case "$umode" in
	seccomp)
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
			echo "boot check $target: stub filter: $(grep -c '^stubfilter-seccomp: pass' "$dir/stubfilter/log.txt") cases pass (mmap, munmap over the stub or with another FD or flags, clone of a process: killed; guest calls: trapped; the calls of hostdev= only with it)"
		else
			echo "boot check $target: stub filter: skipped: no STUB_SRC"
		fi
		;;
	esac
}

# uml_results: what the host saw of the main boot.
uml_results() {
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
	# holds it between batches. In ptrace mode this fails the check (T-061);
	# seccomp mode keeps the physical memory FD on purpose (patch 0016).
	held="$(awk '{ n[$2]++; for (i = 3; i <= NF; i++) if ($i !~ /^0:/) h[$2 " " $i]++ }
		END { for (k in h) { split(k, a, " "); if (h[k] == n[a[1]] && n[a[1]] == 3) print "stub " a[1] " FD " a[2] } }' "$dir/stubfd.txt" | sort)"
	nstub="$(awk '$1 == 1' "$dir/stubfd.txt" | wc -l)"
	echo "boot check $target: stub FDs ($nstub stubs):$(awk '$1 == 1 { $1 = ""; printf " [stub%s]", $0 }' "$dir/stubfd.txt")"
	if [ "$umode" = ptrace ] && { [ "$nstub" = 0 ] || [ -n "$held" ]; }; then
		echo "boot check $target: fail: a stub process holds an FD of the kernel between batches, or no stub found: ${held:-no stub}" >&2
		exit 1
	fi
	# seccomp mode without hostdev=: the socket and the memory file, no other FD.
	other="$(awk '{ for (i = 3; i <= NF; i++) if ($i !~ /^[03]:/) print "stub " $2 " FD " $i }' "$dir/stubfd.txt" | sort -u)"
	if [ "$umode" != ptrace ] && [ -n "$other" ]; then
		echo "boot check $target: fail: a stub holds another FD of the kernel: $other" >&2
		exit 1
	fi
	# Each stub runs under a seccomp filter of its own (Seccomp: 2, and more
	# filters than the kernel process has: a container gives its filter to
	# both): in seccomp mode the filter of the hand-off, in ptrace mode the
	# filter of patches 0026 and 0161 (T-062), which kills the stub on an
	# escaped host call.
	nofilter="$(awk '$3 != 2 || $4 < 1 { print "stub " $2 " Seccomp: " ($3 == "" ? "none" : $3) ", filters of its own: " ($4 == "" ? "?" : $4) }' "$dir/stubsec.txt" | sort -u)"
	echo "boot check $target: stub seccomp: $(awk '{ print $3 }' "$dir/stubsec.txt" | sort | uniq -c | awk '{ printf "%s%s x%s", s, $2, $1; s = ", " }')"
	if [ -n "$nofilter" ]; then
		echo "boot check $target: fail: a stub runs without a seccomp filter: $nofilter" >&2
		exit 1
	fi
	uml_maps_check
	pmode=seccomp; ! grep -aq 'UML userspace mode: ptrace' "$dir/boot2.log" || pmode=ptrace
	pool_check "$dir/console.log" "$dir/pool.txt" "$pmode" 1
	case "$target ${UML_EXTRA:-} ${UML_SMP4:-} $umode" in
	uml-smp\ *ptrace) ;;
	uml-smp\ *ncpus=* | uml-smp\ *off\ *) echo "boot check $target: ncpus=4: skipped (UML_EXTRA or UML_SMP4)" ;;
	uml-smp\ *) grep -aq 'PODOS-BOOT-OK' "$dir/console.log" && smp4_boot ;;
	esac
	rm -f "$dir/swap.img"
}
