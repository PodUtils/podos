#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The KVM test of the Incus profile: boot a copy of the base image with
# the bundle as a second, read-only disk and no NIC, and run guest-test.sh
# (the negative cases, install, check, canary) in the guest.
#
#   images/incus/kvm-test.sh KERNEL BASE.ext4 BUNDLE.erofs WORKDIR
#
#   KERNEL  the bzImage or Image of native-ARCH of the same release
#   ARCH    from the host (amd64 or arm64): KVM runs the guest natively
#
# QEMU is the static QEMU of a podos release (kernels/linux/boot/qemu.sh);
# INCUS_QEMU names another emulator. The lines of the guest go to
# WORKDIR/incus.txt and the full console to WORKDIR/incus.log. Needs a
# working /dev/kvm and debugfs. TCG is not a qualified rung of this test.
# Exit codes: 0 every case passed, 1 a case failed or no result, 64 usage.
set -euo pipefail

[ $# -eq 4 ] || { echo "usage: $0 KERNEL BASE.ext4 BUNDLE.erofs WORKDIR" >&2; exit 64; }
kernel="$1" base="$2" bundle="$3" dir="$4"
here="$(cd "$(dirname "$0")" && pwd)"
timeout_s="${INCUS_TIMEOUT:-1500}"
die() { echo "kvm-test.sh: $1" >&2; exit "${2:-1}"; }
case "$(uname -m)" in
x86_64) guest=x86_64 machine="-M pc" console=ttyS0 ;;
aarch64) guest=aarch64 machine="-M virt" console=ttyAMA0 ;;
*) die "no KVM test for the host $(uname -m)" 64 ;;
esac
for f in "$kernel" "$base" "$bundle"; do [ -f "$f" ] || die "no file $f" 64; done
[ -w /dev/kvm ] || die "no working /dev/kvm"
mkdir -p "$dir"
qemu="${INCUS_QEMU:-$("$here/../../kernels/linux/boot/qemu.sh" "$guest" "$dir/qemu")}"
disk="$dir/incus-root.ext4"
log="$dir/incus.log"
cp --sparse=always "$base" "$disk"
trap 'rm -f "$disk"' EXIT
unit=/etc/systemd/system/podos-incus-test.service
cat >"$dir/unit" <<'EOF'
[Unit]
Description=podos: the KVM test of the Incus profile
After=multi-user.target

[Service]
Type=oneshot
TimeoutStartSec=1200
StandardOutput=journal+console
StandardError=journal+console
ExecStart=/usr/local/sbin/podos-incus-test
ExecStartPost=/bin/systemctl poweroff --no-block

[Install]
WantedBy=multi-user.target
EOF
debugfs -w -f - "$disk" >/dev/null 2>&1 <<EOF
write $here/guest-test.sh /usr/local/sbin/podos-incus-test
sif /usr/local/sbin/podos-incus-test mode 0100755
write $dir/unit $unit
symlink /etc/systemd/system/multi-user.target.wants/podos-incus-test.service $unit
EOF
grep -q 'Mode:  0755' < <(debugfs -R "stat /usr/local/sbin/podos-incus-test" "$disk" 2>/dev/null) ||
	die "cannot write the test into $disk"
rc=0
# shellcheck disable=SC2086
timeout "$timeout_s" "$qemu" $machine -enable-kvm -cpu host -m "${INCUS_MEM:-1536}" -smp 2 \
	-nographic -no-reboot -nic none -kernel "$kernel" \
	-drive "file=$disk,if=virtio,format=raw" \
	-drive "file=$bundle,if=virtio,format=raw,readonly=on" \
	-append "root=/dev/vda rw console=$console panic=-1" </dev/null >"$log" 2>&1 || rc=$?
tr -d '\r' <"$log" | grep -ao 'PODOS-INCUS.*' >"$dir/incus.txt" || true
cat "$dir/incus.txt"
grep -qx 'PODOS-INCUS-RESULT pass' "$dir/incus.txt" && exit 0
echo "kvm-test.sh: no pass line (QEMU exit $rc); the last lines:" >&2
tail -n 25 "$log" >&2
exit 1
