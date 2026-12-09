#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# A manual reproducer of patch linux-7.3.7/0026 (T-062): inject one host
# system call into the code of the ptrace stub of a running uml kernel,
# and show that the seccomp filter of the stub kills the stub.
#
#   kernels/linux/boot/stub-inject.sh IMAGE INIT NR WORKDIR
#
# IMAGE is a uml binary (with its symbols), INIT the static /init of the
# boot check (WORKDIR/uml/root/init of check.sh), NR the x86_64 number
# of the system call (216 remap_file_pages, 25 mremap). The script boots
# IMAGE with "idle 6000" and "bench 300" in /checks. While /init sleeps,
# it writes "mov $NR,%eax; syscall; int3" over stub_syscall_handler() in
# the physical memory file of the kernel (FD 3 of the UML process). The
# next batch of the stub runs that code under PTRACE_CONT, as an escaped
# system call of guest code would run.
#
# With 0026: the host kernel log has a seccomp line of comm
# "uml-userspace" with sig=31 and syscall=NR, the console shows
# "wait_stub_done : failed to wait for SIGTRAP ... status = 0x1f", and
# the guest init dies. Without 0026: no seccomp line; the call runs on
# the host. The host kernel log needs dmesg rights.
# Exit codes: 0 the stub died of SIGSYS, 1 it did not, 64 usage.
set -uo pipefail

[ $# -eq 4 ] || { echo "usage: $0 IMAGE INIT NR WORKDIR" >&2; exit 64; }
image="$1" init="$2" nr="$3" dir="$4/stub-inject-$3"
readelf="${READELF:-readelf}"
rm -rf "$dir" && mkdir -p "$dir/root" "$dir/uml"
cp "$init" "$dir/root/init"
printf '%s\n' "idle 6000" "bench 300" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet -R 0:0) | gzip -9n >"$dir/init.cpio.gz"

# The first 32 bytes of stub_syscall_handler(), at the start of the
# section .syscall_stub, find the stub code in the memory file.
off="$("$readelf" -SW "$image" | awk '{ for (i = 1; i < NF; i++) if ($i == ".syscall_stub") print $(i + 3) }')"
[ -n "$off" ] || { echo "stub-inject: no section .syscall_stub in $image" >&2; exit 1; }
code="$(od -An -tx1 -v -j $((16#$off)) -N 32 "$image" | tr -d ' \n')"

timeout -k 5 90 "$image" mem=512M initrd="$dir/init.cpio.gz" con0=fd:0,fd:1 con=null \
	uml_dir="$dir/uml" umid=inj panic=-1 </dev/null >"$dir/console.log" 2>&1 &
uml=$!
for _ in $(seq 300); do grep -aq 'podos-boot: idle' "$dir/console.log" && break; sleep 0.1; done
pid="$(cat "$dir/uml/inj/pid" 2>/dev/null)" || { echo "stub-inject: uml did not start" >&2; kill "$uml"; exit 1; }
dmesg -c >/dev/null 2>&1
python3 -I -c '
import mmap, os, struct, sys
fd = os.open(sys.argv[1], os.O_RDWR)
m = mmap.mmap(fd, os.fstat(fd).st_size)
code = bytes.fromhex(sys.argv[2])
at = m.find(code)
if at < 0 or m.find(code, at + 1) >= 0:
    sys.exit("stub-inject: the stub code is not in the memory file once")
m[at:at + 8] = b"\xb8" + struct.pack("<I", int(sys.argv[3])) + b"\x0f\x05\xcc"
print("stub-inject: syscall", sys.argv[3], "written at offset", hex(at))
' "/proc/$pid/fd/3" "$code" "$nr" || { kill "$uml"; exit 1; }
wait "$uml"
rm -rf "$dir/uml"
grep -a 'wait_stub_done\|Kernel panic' "$dir/console.log"
line="$(dmesg 2>/dev/null | grep -a 'comm="uml-userspace"' | grep -a "sig=31 .*syscall=$nr ")"
if [ -n "$line" ]; then
	echo "stub-inject: pass: the stub died of SIGSYS on syscall $nr: ${line##*comm=}"
	exit 0
fi
echo "stub-inject: the stub did not die of SIGSYS on syscall $nr" >&2
exit 1
