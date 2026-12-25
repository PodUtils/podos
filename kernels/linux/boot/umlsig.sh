#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Host signals and a UML kernel, for check.sh and check-inproc.sh (sourced;
# they set target, dir and image; as: the words that start a program as a
# user with no privilege, or nothing).
# shellcheck shell=bash disable=SC2154
[ -n "${as+x}" ] || as=()

# own DIR: the user of as owns DIR.
own() { [ "${#as[@]}" = 0 ] || chown -R 1000:1000 "$1"; }

# blocked_boot WORD...: one short boot from a parent that blocks each signal
# and ignores SIGCHLD and SIGPIPE. Both survive an execve(), so the kernel
# must set its own state (patches 0056 and 0058): else no timer and no IPI
# reaches a CPU. WORD: more words of the command line.
blocked_boot() {
	local d="$dir/blocked" l="boot check $target: blocked signals"
	rm -rf "$d" && mkdir -p "$d/root" "$d/uml" "$d/tmp"
	cp "$dir/root/init" "$d/root/init"
	printf '%s\n' "cpu 300" "vdso" "pgtables 200" >"$d/root/checks"
	[ "$umode" = ptrace ] || echo "unmap2 10" >>"$d/root/checks"
	(cd "$d/root" && printf 'checks\ninit\n' | cpio -o -H newc --quiet) >"$d/init.cpio"
	own "$d"
	"${as[@]}" env HOME="$d" TMPDIR="$d/tmp" timeout -s KILL 90 python3 -I -c 'import os, signal, sys
for s in (signal.SIGCHLD, signal.SIGPIPE): signal.signal(s, signal.SIG_IGN)
signal.pthread_sigmask(signal.SIG_BLOCK, range(1, signal.NSIG))
os.execv(sys.argv[1], sys.argv[1:])' "$image" mem=512M "$@" initrd="$d/init.cpio" con0=fd:0,fd:1 con=null \
		uml_dir="$d/uml" umid=blocked panic=-1 </dev/null >"$d/console.log" 2>&1 || true
	if ! grep -aq 'PODOS-BOOT-OK' "$d/console.log"; then
		tail -n 12 "$d/console.log" >&2
		echo "$l: fail: a kernel whose parent blocks all signals does not pass its checks in 90 s" >&2
		exit 1
	fi
	echo "$l: pass"
}

# power_off_look DIR PID NAME: what a kernel that does not end does: its
# console, the threads of the kernel and of the stubs (umlstack.py), and the
# tasks of the guest, when the kernel still answers.
power_off_look() {
	echo "== $3: the last lines of the console"
	tail -n 25 "$1/console.log"
	echo "== $3: the host threads"
	python3 -I "$here/umlstack.py" "$2" "$image"
	echo "== $3: sysrq t and w"
	timeout 10 python3 -I "$here/mconsole.py" "$1/uml/po/mconsole" "sysrq t" | tail -n 5
	timeout 10 python3 -I "$here/mconsole.py" "$1/uml/po/mconsole" "sysrq w" | tail -n 5
	sleep 1
	tail -n +"$(($(wc -l <"$1/console.log") - 250))" "$1/console.log" | cut -c1-160
}

# power_off_one DIR K WORD...: boot K of power_off_boots. One line to DIR/K.out.
power_off_one() {
	local o="$1/$2.out" look="$1/$2.look" d="$1/$2" k="$2" sig=TERM p rc=0 n0="" n1="" r=ok
	shift 2
	[ $((k % 2)) = 0 ] || sig=INT
	mkdir -p "$d/uml" && truncate -s 16M "$d/disk" && mkfs.ext4 -q -F "$d/disk" && own "$d" || return 1
	"${as[@]}" env HOME="$d" TMPDIR="$d" "$image" mem=128M "$@" initrd="$d/../init.cpio" con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid=po \
		panic=-1 ubd0="$d/disk" </dev/null >"$d/console.log" 2>&1 &
	p=$!	# setpriv and env execute the next program: the PID stays
	for _ in $(seq 600); do grep -aq 'sigload: wrote' "$d/console.log" && break; sleep 0.05; done
	# Another moment for each boot, up to 0.7 s.
	sleep "0.$((k * 13 % 70 + 100))"
	n0="$(grep -a 'sigload: wrote' "$d/console.log" | tail -n 2 | sed -n 1p | tr -dc '0-9\n' | tail -c 9)"
	kill -s "$sig" "$p"
	for _ in $(seq 600); do kill -0 "$p" 2>/dev/null || break; sleep 0.05; done
	if kill -0 "$p" 2>/dev/null; then
		r="did not end in 30 s"
		power_off_look "$d" "$p" "SIG$sig, boot $k" >"$look" 2>&1
		kill -KILL "$p" 2>/dev/null
	fi
	wait "$p" 2>/dev/null || rc=$?
	if grep -aq 'Kernel panic' "$d/console.log"; then r="$(grep -a 'Kernel panic' "$d/console.log" | sed -n 1p | cut -c1-90)"
	elif [ "$r" = ok ] && ! grep -aq 'reboot: Power down' "$d/console.log"; then r="no power-off, exit $rc"; fi
	# The first run replays the journal (exit 1), the second finds no fault.
	e2fsck -fy "$d/disk" >"$d/fsck.txt" 2>&1 || [ $? = 1 ] || r="$r; e2fsck cannot repair the disk"
	e2fsck -fn "$d/disk" >>"$d/fsck.txt" 2>&1 || r="$r; the file system is not clean"
	n1="$(debugfs -R 'cat /last' "$d/disk" 2>/dev/null | tr -dc '0-9')"
	[ -n "$n0" ] && [ $((10#${n1:-0})) -ge $((10#$n0)) ] || r="$r; lost: ${n0:-nothing} was written before the signal, ${n1:-nothing} is on the disk"
	echo "SIG$sig: $r" >"$o"
	[ "$r" != ok ] || rm -rf "$d"
}

# power_off_boots N WORD...: N power-offs by a host signal, SIGTERM and SIGINT
# in turns, while the guest makes system calls and writes to an ext4
# (sigload.c). Each must end with a power-off, a clean file system, and the
# last number that the guest wrote before the signal (T-113, patch 0059).
power_off_boots() {
	local d="$dir/poweroff" n="$1" l="boot check $target: power-off" k bad
	shift
	command -v mkfs.ext4 >/dev/null && command -v debugfs >/dev/null ||
		{ echo "$l: skipped: no mkfs.ext4 or debugfs on the host"; return 0; }
	rm -rf "$d" && mkdir -p "$d/root"
	cp "$dir/root/init" "$d/root/init" && echo "sigload /dev/ubda" >"$d/root/checks"
	(cd "$d/root" && printf 'checks\ninit\n' | cpio -o -H newc --quiet) >"$d/init.cpio"
	own "$d"
	for k in $(seq "$n"); do
		(set +e; power_off_one "$d" "$k" "$@") 2>/dev/null &
		[ $((k % 4)) != 0 ] || wait
	done
	wait
	bad="$(cat "$d"/*.out | grep -vc ': ok$' || true)"
	if [ "$bad" != 0 ] || [ "$(cat "$d"/*.out | wc -l)" != "$n" ]; then
		cat "$d"/*.out | sort | uniq -c | sort -rn | sed -n 1,12p >&2
		cat "$d"/*.look 2>/dev/null | sed -n 1,400p >&2 || true
		echo "$l: fail: $bad of $n power-offs by a host signal, $(cat "$d"/*.out | wc -l) results" >&2
		exit 1
	fi
	rm -rf "$d"
	echo "$l: $n power-offs by SIGTERM and SIGINT of a busy guest: each clean, the last write on the disk"
}

# exit_boots N WORD...: N power-offs by SIGTERM while init makes system calls on
# the other CPU and nobody reads stderr (slowerr.py, T-161). The CPU that exits
# must stop the other CPUs before it kills the stubs (patch 0120).
exit_boots() {
	local d="$dir/exit" n="$1" l="boot check $target: exit" k o
	shift
	rm -rf "$d" && mkdir -p "$d/root"
	cp "$dir/root/init" "$d/root/init" && echo "sigload -" >"$d/root/checks"
	(cd "$d/root" && printf 'checks\ninit\n' | cpio -o -H newc --quiet) >"$d/init.cpio"
	for k in $(seq "$n"); do
		mkdir -p "$d/$k/uml"
		own "$d"
		if ! o="$("${as[@]}" env HOME="$d/$k" TMPDIR="$d/$k" python3 -I "$here/slowerr.py" "$d/$k/console.log" "$image" mem=128M "$@" \
			initrd="$d/init.cpio" con0=fd:0,fd:1 con=null uml_dir="$d/$k/uml" umid=po panic=-1)"; then
			power_off_look "$d/$k" "${o##* }" "SIGTERM, boot $k" >&2 || true
			kill -KILL "${o##* }" 2>/dev/null || true
			echo "$l: fail: boot $k of $n: ${o% *}" >&2
			exit 1
		fi
	done
	rm -rf "$d"
	echo "$l: $n power-offs with a busy init on the other CPU and a slow stderr: each ended with 0"
}
