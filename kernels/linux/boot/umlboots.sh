#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The boots of a UML target after the main one, for check.sh (sourced; it sets
# target, dir, image, zig and here). Add a boot here.
# shellcheck shell=bash disable=SC2154

# uml_more_boots: the boots that a run with UML_EXTRA does not repeat.
uml_more_boots() {
	[ -z "${UML_EXTRA:-}" ] || return 0
	noperso_boots 6
	w=("${mwords[@]}")
	same_src_boots "${w[@]}"
	blocked_boot "${w[@]}"
	power_off_boots "${UML_POWEROFFS:-50}" "${w[@]}"
	[ "$umode" = ptrace ] || exit_boots 5 "${w[@]}"
	# Discards and flushes of the disk, hostfs (#77), the growth of the disk, and what
	# host threads write for the console and hostfs (T-207).
	# strace, which counts the discards, and ptrace mode do not go together.
	[ "$umode" != ptrace ] || export DISCARD_CALLS=off
	# The other modes and hosts, programs with threads, hostdev= (umlmodes.sh).
	! grep -aq 'PODOS-BOOT-OK' "$dir/console.log" || mode_checks
	# Free pages in the lists of other CPUs (T-176).
	[ "$umode" = ptrace ] || "$here/pcpfull.sh" "$target" "$image" "$dir" "$zig" ncpus=4 seccomp=on
	for s in discard ubdsync hostfs grow hostjob hostwrite lostio; do "$here/$s.sh" "$target" "$image" "$dir" "$zig" "${w[@]}"; done
}

# uml_last_boots: the boots after all checks passed.
uml_last_boots() {
	# The COW file of ubd: three boots, the bitmap, e2fsck (cow.sh, T-087).
	case "$target:${UML_EXTRA:-}${UML_MODE:-}" in
	uml-smp-bbr3:) "$here/cow.sh" "$target" "$image" "$dir" "$zig" ;;
	uml-smp:) for w in "ncpus=1 seccomp=on" "ncpus=4 seccomp=on"; do
			# shellcheck disable=SC2086 # $w is a list of words.
			"$here/cow.sh" "$target" "$image" "$dir" "$zig" $w
		done ;;
	*:ptrace) "$here/cow.sh" "$target" "$image" "$dir" "$zig" "${mwords[@]}" ;;
	esac
	case "$target:${UML_EXTRA:-}${UML_MODE:-}" in
	uml-smp:|uml-smp-bbr3:)
		# A measurement: its fault goes to bench.txt and does not fail the check.
		"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/pin-init" "$here/pin-init.c"
		python3 -I "$here/pin-spread.py" "$image" "$dir/pin-init" "$dir/pin-spread" 2>&1 |
			tee -a "$dir/bench.txt" || echo "pin-spread: no complete result" | tee -a "$dir/bench.txt"
		;;
	esac
}
