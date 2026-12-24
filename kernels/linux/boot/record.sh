#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Write the record of the boot checks of a kernel, WORKDIR/TARGET/record.txt,
# from which kernels/linux/bootreq.py makes boot_requirements of the manifest
# (T-085). check.sh and check-inproc.sh start it after their checks passed.
#
#   kernels/linux/boot/record.sh TARGET IMAGE WORKDIR ZIG
#
# Lines of the record:
#   image SHA256              the kernel that booted
#   boot MODE NCPUS           a boot that passed, with the number of CPUs that
#                             the kernel log gives, not the one of a command line
#   refused MODE NEED ok|fail the boot on a host that refuses NEED (hostneeds.c)
#   gvisor MODE ok|fail       the boot in a gVisor sandbox (gvisor.sh)
# A native x86_64 or PVM guest kernel boots one time more with KVM when
# /dev/kvm can be opened. UML_GVISOR=require: no sandbox is a failure.
# Exit codes: 0 done, 1 a boot that must pass failed, 64 usage.
set -euo pipefail

[ $# -eq 4 ] || { echo "usage: $0 TARGET IMAGE WORKDIR ZIG" >&2; exit 64; }
target="$1" image="$(realpath "$2")" work="$(realpath "$3")" zig="$4"
dir="$work/$target"
here="$(cd "$(dirname "$0")" && pwd)"
rec="$dir/record.txt"
fail() { echo "boot record $target: fail: $*" >&2; exit 1; }
say() { echo "$*" >>"$rec.new"; }

# cpus LOG: the number of CPUs of the last boot in a console log: the line of
# patch 0005 for UML, else the line of smp_init(); nothing without one.
cpus() {
	LC_ALL=C sed -nE 's/\r$//; s/.*UML userspace mode: .*, ncpus ([0-9]+)$/\1/p; s/.*smp: Brought up [0-9]+ nodes?, ([0-9]+) CPUs?$/\1/p' "$1" | tail -n 1
}

# uml_mode LOG: the mode that the kernel log names (UML_EXTRA can change it).
uml_mode() { if grep -aq 'UML userspace mode: ptrace,' "$1"; then echo uml-ptrace; else echo uml-seccomp; fi; }

# booted MODE LOG: a line for a boot that passed.
booted() {
	local n
	grep -aq 'PODOS-BOOT-OK' "$2" || fail "$1: no PODOS-BOOT-OK in $2"
	n="$(cpus "$2")"
	[ -n "$n" ] || fail "$1: no kernel-log line with the number of CPUs in $2"
	say "boot $1 $n"
}

# The words that start a UML mode, and its name in the kernel log.
words() { case "$1" in uml-ptrace) echo "seccomp=off" ;; uml-seccomp) echo "seccomp=on" ;; esac; }
inlog() { case "$1" in uml-ptrace) echo "mode: ptrace," ;; uml-seccomp) echo "mode: seccomp," ;; *) echo "in the kernel's process," ;; esac; }

# try MODE NEED NCPUS: boot in MODE on a host that refuses NEED ("none").
try() {
	local w
	w="$(words "$1")"
	log="$d/$1-$2-$3.log"
	rm -rf "$d/uml" && mkdir -p "$d/uml"
	# A process of a failed boot must not live on: the kernel ends by its name,
	# and its stubs with it (PR_SET_PDEATHSIG).
	# The subshell puts the line of bash about an aborted kernel into the log.
	# shellcheck disable=SC2086 # $w is a list of words.
	(env -i PATH=/usr/bin:/bin HOME="$d/uml" TMPDIR="$dir/tmp" timeout -k 5 40 "$d/hostneeds" "$2" "$d/linux" mem=512M ncpus="$3" $w \
		initrd="$d/init.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid=rec panic=-1 </dev/null; exit) >"$log" 2>&1 || true
	pkill -KILL -f "^$d/linux " 2>/dev/null || true
	grep -aq 'PODOS-BOOT-OK' "$log" && grep -aqF "$(inlog "$1")" "$log"
}

# box SECONDS PROGRAM [ARG...]: a program of $d/box in a gVisor sandbox. The
# caller judges the output: gvisor.sh can fail after the program ended. The
# output goes through a pipe: the sandbox writes a file at its own offset, over
# the lines of others.
box() {
	sudo -n true || return 1
	local s="$1"
	shift
	{ "$here/gvisor.sh" "$work" "$d/box" "$s" "$@" 2>&1 || true; } | cat
}

uml() {
	local m n need modes d log lim=1 rc
	d="$dir/record" && rm -rf "$d" && mkdir -p "$d/root" "$dir/tmp"
	"$zig" cc -target x86_64-linux-musl -static -Os -Werror -o "$d/hostneeds" "$here/hostneeds.c"
	cp "$image" "$d/linux" && chmod 755 "$d/linux"
	cp "$dir/root/init" "$d/root/init"
	# Processes and threads, a fault, the clocks and a signal: what a guest
	# uses at once. The checks of the target ran before.
	printf '%s\n' "fs tmpfs" "vdso" "sigbus" "bench 20" >"$d/root/checks"
	[ "$target" != uml-inproc ] || sed -i /sigbus/d "$d/root/checks"
	(cd "$d/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
	case "$target" in
	uml-inproc) modes=uml-inproc lim=2 ;;
	uml) modes=uml-ptrace ;; # bootreq.py, modes_of()
	*) modes="uml-ptrace uml-seccomp" lim=2 ;;
	esac
	for m in $modes; do
		for n in $(seq "$([ "$m" = uml-ptrace ] && echo 1 || echo "$lim")"); do
			try "$m" none "$n" || { tail -n 20 "$log" >&2; fail "$m with $n CPUs does not boot"; }
			booted "$m" "$log"
		done
		for need in $("$d/hostneeds" list); do
			# A boot that fails one time by chance is no need.
			if try "$m" "$need" "$n" || try "$m" "$need" "$n"; then say "refused $m $need ok"; else say "refused $m $need fail"; fi
		done
		# gVisor: first a program that must run, so that a host with no
		# sandbox is not taken for a kernel that does not run in one.
		mkdir -p "$d/box" && cp "$d/linux" "$d/init.cpio.gz" "$d/hostneeds" "$d/box/"
		if box 60 /hostneeds list >"$d/gvisor.log" 2>&1 && grep -qx ptrace "$d/gvisor.log"; then
			rc=ok
			# shellcheck disable=SC2046 # words of the command line.
			box 90 /linux mem=512M ncpus="$n" $(words "$m") initrd=/init.cpio.gz \
				con0=fd:0,fd:1 con=null uml_dir=/tmp/uml umid=rec panic=-1 >"$d/$m-gvisor.log" 2>&1 || true
			grep -aq 'PODOS-BOOT-OK' "$d/$m-gvisor.log" || rc=fail
			say "gvisor $m $rc"
			[ $rc = ok ] || echo "boot record $target: gVisor: $m: $(grep -a "Kernel panic\|Attempted to kill\|^um: host: " "$d/$m-gvisor.log" | sed -n 1p | cut -c1-160)"
		elif [ "${UML_GVISOR:-}" = require ]; then
			tail -n 5 "$d/gvisor.log" >&2 || true
			fail "UML_GVISOR=require, but no gVisor sandbox starts"
		else
			echo "boot record $target: gVisor: skipped: no sandbox starts on this host: $(tail -n 1 "$d/gvisor.log")"
		fi
	done
	rm -rf "$d/box" "$d/linux" "$d/uml"
}

# kvm: the same initramfs with the CPU of the host.
kvm() {
	local q log="$dir/kvm.log"
	[ "$(uname -m)" = x86_64 ] && [ -w /dev/kvm ] || { echo "boot record $target: KVM: skipped: no /dev/kvm to write"; return 0; }
	q="$("$here/qemu.sh" x86_64 "$work")"
	for _ in 1 2; do
		# The checks of the initramfs want the swap disk of check.sh, /dev/vda.
		rm -f "$dir/kvm-swap.img" && truncate -s 128M "$dir/kvm-swap.img"
		timeout 120 "$q" -M pc -accel kvm -cpu host -m 1G -smp 2 -nographic -no-reboot -kernel "$image" -initrd "$dir/init.cpio.gz" \
			-drive "file=$dir/kvm-swap.img,format=raw,if=none,id=swap" -device virtio-blk-pci,drive=swap \
			-append "console=ttyS0 panic=-1" </dev/null >"$log" 2>&1 || true
		rm -f "$dir/kvm-swap.img"
		! grep -aq 'PODOS-BOOT-OK' "$log" || { booted kvm-guest "$log"; return 0; }
	done
	tail -n 20 "$log" >&2
	fail "no boot with KVM"
}

rm -f "$rec" "$rec.new"
say "image $(sha256sum <"$image" | cut -d' ' -f1)"
case "$target" in
uml-inproc) booted uml-inproc "$dir/console.log"; uml ;;
uml) booted "$(uml_mode "$dir/boot2.log")" "$dir/boot2.log"; uml ;;
uml-*)
	booted "$(uml_mode "$dir/boot2.log")" "$dir/boot2.log"
	[ ! -f "$dir/smp4/console.log" ] || booted uml-seccomp "$dir/smp4/console.log"
	uml
	;;
native-x86_64 | pvm-guest) booted tcg-guest "$dir/console.log"; kvm ;;
*) booted tcg-guest "$dir/console.log" ;;
esac
mv "$rec.new" "$rec"
sed "s/^/boot record $target: /" "$rec"
