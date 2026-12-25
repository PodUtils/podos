#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The stub processes of a UML target, for check.sh (sourced; it sets
# target, dir and timeout_s).
# shellcheck shell=bash disable=SC2154

# stub_fds: when /init prints its "idle" line, list the FDs of each stub
# process (uml-userspace, a child of the UML process) three times, 0.4 s
# apart, into $dir/stubfd.txt: "SAMPLE STUBPID FD:TARGET ...". Bounded by
# $timeout_s; it ends early when the UML process ends. It also writes
# the Seccomp: value of each stub and the number of its own filters (those that
# the kernel process does not have) to $dir/stubsec.txt (T-062), and to
# $dir/stubmaps.txt the name of each mapping of each stub, one time each,
# with _ for a blank: a memory file (DIR/vm_file-* or, with O_TMPFILE,
# DIR/#INODE), [vdso], [stack], a program, and [anon] for a mapping with no
# name (the host names the start stack of the stub [stack] only while it
# holds the start of the stack, which the stub pages can replace);
# $dir/umlvm.txt gets the memory file of the UML process.
stub_fds() {
	local out="$dir/stubfd.txt" uml="" i p c pp f t fds own -
	# A process, an FD or a map can go while this reads it: no fault, also
	# when the caller runs under set -e.
	set +e
	for _ in $(seq $((timeout_s * 10))); do
		grep -aq 'podos-boot: idle' "$dir/console.log" 2>/dev/null && break
		if [ -z "$uml" ]; then uml="$(cat "$dir/uml/boot/pid" 2>/dev/null)"
		elif ! [ -d "/proc/$uml" ]; then return 0; fi
		sleep 0.1
	done
	uml="$(cat "$dir/uml/boot/pid" 2>/dev/null)" || return 0
	awk '$6 ~ /\/(vm_file-|#[0-9]+$|memfd:uml-physmem)/ { print $6; exit }' "/proc/$uml/maps" >"$dir/umlvm.txt" 2>/dev/null
	own="$(awk '$1 == "Seccomp_filters:" { print $2 }' "/proc/$uml/status" 2>/dev/null)"
	for i in 1 2 3; do
		for p in /proc/[0-9]*; do
			{ read -r _ c _ pp _ <"$p/stat"; } 2>/dev/null || continue
			if [ "$c" != "(uml-userspace)" ] || [ "$pp" != "$uml" ]; then continue; fi
			fds=""
			for f in "$p"/fd/*; do
				if [ -L "$f" ]; then t="$(readlink "$f")"; fds="$fds ${f##*/}:${t// /_}"; fi
			done
			echo "$i ${p#/proc/}$fds" >>"$out"
			# The seccomp mode of the stub: 2 (a filter) in both modes.
			# Each host thread of it (patch 0067) has the filter.
			for t in "$p"/task/[0-9]*; do
				echo "$i ${p#/proc/} $(awk -v own="${own:-0}" '$1 == "Seccomp:" { m = $2 } $1 == "Seccomp_filters:" { n = $2 - own } END { print m, n }' "$t/status" 2>/dev/null)" >>"$dir/stubsec.txt"
			done
			echo "$i ${p#/proc/} $(awk '{ n = $6; for (i = 7; i <= NF; i++) if ($i != "(deleted)") n = n "_" $i; m[n == "" ? "[anon]" : n] = 1 }
				END { for (k in m) printf " %s", k }' "$p/maps" 2>/dev/null)" >>"$dir/stubmaps.txt"
		done
		sleep 0.4
	done
}

# host_maps_check LOG: each mapping of each stub is on this list, in both
# modes, because the guest code runs in the stub (T-079):
#   - the memory file of the UML process ($dir/umlvm.txt)
#   - [vsyscall], a fixed page of the host that no process can unmap
#   - with the host clock only (patch 0041 for uml, 0042 for seccomp mode;
#     T-060): the host [vdso], [vvar] and [vvar_vclock]. Then each stub must
#     have a [vdso].
# A stub with an empty list ended between the look at it and the read of its
# map: it does not count. LOG is the console of the boot. The line of the check starts with $label.
host_maps_check() {
	local md hc hm bad
	md=seccomp; grep -aq 'UML userspace mode: ptrace' "$1" && md=ptrace
	hc=0; ! grep -aq "vDSO clock: the host's" "$1" || hc=1
	bad="$(awk -v hc=$hc -v cur="$(cat "$dir/umlvm.txt")" 'NF > 2 { v = 0; for (i = 3; i <= NF; i++) {
			if ($i == "[vdso]") v = 1
			if ($i != cur && $i != "[vsyscall]" && !(hc && $i ~ /^\[(vdso|vvar|vvar_vclock)\]$/)) print "stub " $2 " maps " $i }
		if (hc && !v) print "stub " $2 " has no [vdso]" }' "$dir/stubmaps.txt" | sort -u)"
	hm="$(awk '{ for (i = 3; i <= NF; i++) if ($i ~ /^\[/) n[$i]++ } END { for (k in n) { printf "%s%s x%s", s, k, n[k]; s = ", " } }' "$dir/stubmaps.txt")"
	echo "$label: $md mode: host mappings in the stubs (host clock $hc): ${hm:-none}${bad:+; fault: ${bad//$'\n'/, }}"
	if ! awk 'NF > 2 { n = 1 } END { exit !n }' "$dir/stubmaps.txt" || [ -n "$bad" ]; then
		echo "$label: fail: a stub maps something of the host that is not on the list of host_maps_check, or no stub was found" >&2
		return 1
	fi
}

# uml_maps_check: after the reboot of the guest (init.c), a stub that maps
# a memory file other than that of the UML process is a stub of the first
# boot (T-074). Then host_maps_check.
uml_maps_check() {
	local cur stale pin1 pin2
	if ! grep -aq 'podos-boot: reboot: second boot' "$dir/console.log"; then
		echo "boot check $target: fail: the guest did not boot a second time after its reboot" >&2
		exit 1
	fi
	cur="$(cat "$dir/umlvm.txt")"
	stale="$(awk -v cur="$cur" '{ for (i = 3; i <= NF; i++) if ($i ~ /\/(vm_file-|#[0-9]+$|memfd:uml-physmem)/ && $i != cur) print "stub " $2 " maps " $i }' \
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
	label="boot check $target" host_maps_check "$dir/boot2.log" || exit 1
}

# noperso_boots N: N short boots where the host refuses personality(), as a
# container does (noperso.c). "badexec" (nxjump.c) also gives the pool stubs
# that ran nothing (patch 0055). The stubs then have random addresses. In each
# boot the kernel must use the host clock, and the stubs must map no start
# stack: the stub pages are above both (patch 0054). Without the patch about
# half of the boots fail.
# Each stub must move its host vDSO to the same address (patch 0057), and the
# kernel log of each boot must say so: a newer host puts the vDSO of half of
# the programs below the end of the guest addresses (0x7f8000000000), and a
# child that is forked in the vDSO needs it at the address of its parent
# ("forksig"). "vdso" and "badexec" read the clock.
noperso_boots() {
	local d="$dir/noperso" k w l="boot check $target: noperso" words=() moved=0
	rm -rf "$d" && mkdir -p "$d/root" "$d/tmp"
	"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/noperso" "$here/noperso.c"
	cp "$dir/root/init" "$d/root/init" && printf '%s\n' "vdso" "hostvdso 0" "forksig 2" "badexec 3000" >"$d/root/checks"
	(cd "$d/root" && printf 'checks\ninit\n' | cpio -o -H newc --quiet) >"$d/init.cpio"
	words=("${mwords[@]}")
	for k in $(seq "$1"); do
		rm -rf "$d/uml" && mkdir -p "$d/uml"
		: >"$d/stubfd.txt"; : >"$d/stubsec.txt"; : >"$d/stubmaps.txt"; : >"$d/umlvm.txt"
		: >"$d/console.log"	# else stub_fds can see the "idle" of the last boot
		dir="$d" timeout_s=60 stub_fds & w=$!
		env TMPDIR="$d/tmp" timeout -k 5 60 "$d/noperso" "$image" mem=512M "${words[@]}" initrd="$d/init.cpio" con0=fd:0,fd:1 con=null \
			uml_dir="$d/uml" umid=boot panic=-1 </dev/null >"$d/console.log" 2>&1 || true
		wait "$w" 2>/dev/null || true
		if ! grep -aq 'PODOS-BOOT-OK' "$d/console.log" || ! grep -aq "vDSO clock:" "$d/console.log"; then
			tail -n 20 "$d/console.log" >&2; echo "$l: fail: boot $k does not pass" >&2; exit 1
		fi
		! grep -aqF 'a stub moved its host vDSO' "$d/console.log" || moved=$((moved + 1))
		dir="$d" label="$l: boot $k" host_maps_check "$d/console.log" || exit 1
		# The kernel says "the host's" from the clocksource of the host; a
		# guest process has the clock only when its stub gives the function.
		if grep -aq "vDSO clock: the host's" "$d/console.log" && ! grep -aq 'hostvdso: the host vDSO system call is trapped' "$d/console.log"; then
			echo "$l: fail: boot $k: the kernel has the host clock, but the stub gives no host function" >&2; exit 1
		fi
		if grep -aq "vDSO clock: the host's" "$d/console.log" && grep -aq 'forksig: 0 forks' "$d/console.log"; then
			echo "$l: fail: boot $k: forksig made no fork inside the host clock function: it tested nothing" >&2; exit 1
		fi
	done
	echo "$l: $1 boots pass with random stub addresses; $moved with a moved vDSO"
	if [ "$moved" != "$1" ] && grep -aq "vDSO clock: the host's" "$d/console.log"; then
		echo "$l: fail: the stubs did not move their vDSO to one address in each boot" >&2; exit 1
	fi
}
