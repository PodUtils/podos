#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The stub processes of a UML target, for check.sh (sourced; it sets
# target, dir and timeout_s).
# shellcheck shell=bash disable=SC2154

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
# boot (T-074). The guest code runs in the stub in both modes: it must not
# map the host [stack] or [anon]; it maps the host [vdso] and [vvar] only
# for the host clock (patch 0041 for uml, 0042 for seccomp mode; T-060,
# T-079), and then each stub must.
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
	# Both modes: guest code runs in the stub (T-079).
	md=seccomp; grep -aq 'UML userspace mode: ptrace' "$dir/boot2.log" && md=ptrace
	hc=0; ! grep -aq "vDSO clock: the host's" "$dir/boot2.log" || hc=1
	hostmaps="$(awk -v hc=$hc '{ v = 0; for (i = 3; i <= NF; i++) { if ($i == "[vdso]") v = 1; if ($i ~ /^\[/ && !(hc && $i ~ /^\[(vdso|vvar|vvar_vclock)\]$/)) print "stub " $2 " maps " $i }
		if (hc && !v) print "stub " $2 " has no [vdso]" }' "$dir/stubmaps.txt" | sort -u)"
	hm="$(awk '{ for (i = 3; i <= NF; i++) if ($i ~ /^\[/) n[$i]++ } END { for (k in n) { printf "%s%s x%s", s, k, n[k]; s = ", " } }' "$dir/stubmaps.txt")"
	echo "boot check $target: $md mode: host mappings in the stubs (host clock $hc): ${hm:-none}${hostmaps:+; fault: ${hostmaps//$'\n'/, }}"
	if [ -n "$hostmaps" ]; then
		echo "boot check $target: fail: a stub maps the host [stack] or [anon], or a host [vdso] or [vvar] without the host clock" >&2
		exit 1
	fi
}
