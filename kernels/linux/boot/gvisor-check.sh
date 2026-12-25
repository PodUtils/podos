#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The check of a UML kernel in a gVisor sandbox (gvisor.sh; T-151, T-152), on a
# host with root (sudo) and no /dev/kvm needed.
#
#   kernels/linux/boot/gvisor-check.sh TARGET IMAGE WORKDIR ZIG [PASST DISK.ext4.zst]
#
# First the static /init of the boot check (init.c) in each mode of the target:
# page faults, traps, the vDSO, signals against system calls, programs with
# threads. With PASST and DISK (those of gvisor.env) then the Ubuntu disk of vm/:
# the whole vm/boot/check.sh of the release of the disk, in the sandbox. systemd
# with no failed unit, the network, Docker and Podman with an image made in the
# guest, a power-off, and e2fsck.
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail

[ $# -eq 4 ] || [ $# -eq 6 ] || { echo "usage: $0 TARGET IMAGE WORKDIR ZIG [PASST DISK.ext4.zst]" >&2; exit 64; }
target="$1" image="$(realpath "$2")" zig="$4"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$3/gvisor-$target" && dir="$(realpath "$3/gvisor-$target")"
rm -rf "$dir/files" && mkdir -p "$dir/files" "$dir/root"
. "$here/initsrc.sh"
# shellcheck disable=SC2154 # initsrc.sh sets init_src.
"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/root/init" "${init_src[@]}"
cp "$image" "$dir/files/linux" && chmod 755 "$dir/files/linux"

# boot NAME "WORDS" LINE...: one start with LINE... in /checks.
boot() {
	local n="$1" words="$2" rc=0
	shift 2
	printf '%s\n' "$@" >"$dir/root/checks"
	(cd "$dir/root" && printf 'checks\ninit\n' | cpio -o -H newc --quiet -R 0:0) | gzip -1n >"$dir/files/init.cpio.gz"
	# shellcheck disable=SC2086 # WORDS is a list of words.
	"$here/gvisor.sh" "$dir" "$dir/files" 300 /linux mem=1G initrd=/init.cpio.gz con0=fd:0,fd:1 con=null panic=-1 $words >"$dir/$n.log" 2>&1 || rc=$?
	grep -a 'podos-boot\|podos-bench\|^gvisor:' "$dir/$n.log" | sed "s/^/gvisor check $n: /" || true
	if ! grep -aq PODOS-BOOT-OK "$dir/$n.log"; then
		echo "gvisor check $target: fail: $n: exit $rc; the last console lines:" >&2
		tail -n 40 "$dir/$n.log" >&2
		exit 1
	fi
	echo "gvisor check $target: $n: pass"
}

# The order that UML asks for (patch 0126): no event without a signal after it.
"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/files/sigorder" "$here/sigorder.c"
o="$("$here/gvisor.sh" "$dir" "$dir/files" 300 /sigorder epoll 500000 2>&1)" || { echo "gvisor check $target: fail: ${o##*$'\n'}" >&2; exit 1; }
echo "gvisor check $target: ${o##*$'\n'}"

# 2000 ms: in ptrace mode a third of the user time counts as system time there (T-184),
# and the 30 ticks of 300 ms went below the half that the check wants, by chance.
common=("cpu 2000" vdso trapnr cpuinfo sigbus nxjump "preempt 3" "threads 10 8" "bench 300")
boot ptrace "" "${common[@]}"
if [ "$target" != uml ]; then
	boot one-cpu "seccomp=on ncpus=1" "${common[@]}" "threads 10 24"
	boot four-cpus "seccomp=on ncpus=4 uml_threads=4" "${common[@]}" "threads 10 24" "tlbsmp 10" "unmap2 5" thpsplit "forkburst 64 500" \
		"sidebyside 4 ${UML_SIDE:-20}" "benchthreads 200 4"
fi
[ $# -eq 6 ] || exit 0
passt="$(realpath "$5")" disk="$(realpath "$6")"
[ "$target" != uml ] || { echo "gvisor check uml: the disk: not run (ptrace mode, one CPU: it takes too long)"; exit 0; }
# The machine runs as uid 1000, which cannot enter each work directory.
vm="$(mktemp -d /var/tmp/podos-gvisor.XXXXXX)"
trap 'sudo rm -rf "$vm"' EXIT
chmod 755 "$vm"
. "$here/gvisor.env"
top="$(git -C "$here" rev-parse --show-toplevel)"
git -C "$top" cat-file -e "$GVISOR_DISK_COMMIT^{commit}" 2>/dev/null || git -C "$top" fetch -q --depth 1 origin "$GVISOR_DISK_COMMIT"
mkdir "$vm/src" && git -C "$top" archive "$GVISOR_DISK_COMMIT" vm/boot | tar -C "$vm/src" -xf -
# That script shares a directory with uml_dir in it. The kernel refuses that now
# (patch 0084): share the seed alone, under the name that the disk asks for.
# shellcheck disable=SC2016 # words of that script
sed -i 's|"hostfs=$w" podos.hostseed=/seed|"hostfs.seed=$w/seed" podos.hostseed=/seed|' "$vm/src/vm/boot/machine.sh"
grep -q 'hostfs.seed=' "$vm/src/vm/boot/machine.sh" || { echo "gvisor check: no hostfs= word in the script of $GVISOR_DISK_COMMIT" >&2; exit 1; }
rc=0
# fstrim: fallocate() of gVisor makes no hole in a file, so the disk has no discard.
"$here/gvisor.sh" "$dir" / 1500 /usr/bin/env VM_SKIP=fstrim /bin/bash "$vm/src/vm/boot/check.sh" "$image" "$passt" "$disk" "$vm" 2>&1 || rc=$?
if [ "$rc" != 0 ]; then
	echo "gvisor check $target: fail: the Ubuntu disk: exit $rc; the last console lines:" >&2
	sudo tail -n 5 "$vm/vm-check/passt.log" >&2 || true
	sudo tail -n 60 "$vm/vm-check/console" >&2 || true
	exit 1
fi
echo "gvisor check $target: the Ubuntu disk with systemd and Docker: pass"
