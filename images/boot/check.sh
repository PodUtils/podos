#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The cross-rung check of a release: run one podos image on one rung and
# keep the JSON line of /usr/lib/podos/verify (images/files/base).
#
#   images/boot/check.sh IMAGE.ext4 ARCH RUNG KERNEL WORKDIR
#
#   RUNG    container  chroot in new PID and mount namespaces (no systemd)
#           tcg        QEMU without acceleration, a full systemd boot
#           kvm        QEMU with KVM (needs a working /dev/kvm)
#           uml        User-Mode Linux, a full systemd boot (amd64 only)
#   KERNEL  the kernel of the rung: bzImage or Image of native-ARCH for tcg
#           and kvm, the uml binary for uml; unused for container
#
# A machine rung boots a copy of IMAGE.ext4 with podos.verify on the
# command line; podos-verify.service prints the line and powers off.
# The line goes to WORKDIR/RUNG.json. Needs root for container. QEMU is
# the static QEMU of a podos release (kernels/linux/boot/qemu.sh fetches
# it into WORKDIR/qemu), not the QEMU of the host.
# Exit codes: 0 the line was printed, 1 it was not, 64 usage.
set -euo pipefail

[ $# -eq 5 ] || { echo "usage: $0 IMAGE.ext4 ARCH RUNG KERNEL WORKDIR" >&2; exit 64; }
img="$1" arch="$2" rung="$3" kernel="$4" dir="$5"
timeout_s="${BOOT_TIMEOUT:-900}"
mkdir -p "$dir"
log="$dir/$rung.log"
disk="$dir/$rung.ext4"

case "$arch" in
amd64) guest=x86_64 machine="-M pc" console=ttyS0 ;;
arm64) guest=aarch64 machine="-M virt" console=ttyAMA0 ;;
*) echo "boot/check.sh: unknown arch $arch" >&2; exit 64 ;;
esac

set +e
case "$rung" in
container)
	t="$dir/container-root"
	rm -rf "$t" && mkdir -p "$t"
	debugfs -R "rdump / $t" "$img" >/dev/null 2>&1
	timeout "$timeout_s" unshare --mount --pid --fork --mount-proc="$t/proc" \
		chroot "$t" /usr/lib/podos/verify >"$log" 2>"$dir/$rung.err"
	sed -i 's/^/PODOS-VERIFY /' "$log"
	rm -rf "$t"
	;;
tcg | kvm)
	here="$(cd "$(dirname "$0")" && pwd)"
	qemu="$("$here/../../kernels/linux/boot/qemu.sh" "$guest" "$dir/qemu")" || exit 1
	cp --sparse=always "$img" "$disk"
	accel=(-cpu max)
	[ "$rung" = kvm ] && accel=(-enable-kvm -cpu host)
	# shellcheck disable=SC2086
	timeout "$timeout_s" "$qemu" $machine "${accel[@]}" -m 2G -smp 2 -nographic -no-reboot \
		-kernel "$kernel" -drive "file=$disk,if=virtio,format=raw" \
		-append "root=/dev/vda rw console=$console podos.verify panic=-1" </dev/null >"$log" 2>&1
	rm -f "$disk"
	;;
uml)
	[ "$arch" = amd64 ] || { echo "boot/check.sh: uml runs on amd64 only" >&2; exit 64; }
	cp --sparse=always "$img" "$disk"
	timeout "$timeout_s" "$kernel" mem=2G ubd0="$disk" root=/dev/ubda rw con0=fd:0,fd:1 con=null \
		podos.verify panic=-1 </dev/null >"$log" 2>&1
	rm -f "$disk"
	;;
*) echo "boot/check.sh: unknown rung $rung" >&2; exit 64 ;;
esac
rc=$?
set -e
line=$(tr -d '\r' <"$log" | grep -ao 'PODOS-VERIFY {.*}' | head -n 1 | sed 's/^PODOS-VERIFY //') || true
if [ -z "$line" ]; then
	echo "boot/check.sh: $rung: no verify line (exit $rc); the last lines:" >&2
	tail -n 25 "$log" >&2
	exit 1
fi
printf '%s\n' "$line" >"$dir/$rung.json"
echo "boot/check.sh: $rung: $line"
