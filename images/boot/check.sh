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
#           and kvm, the uml-smp binary for uml; unused for container
#
# A machine rung boots a copy of IMAGE.ext4 with podos.verify on the
# command line; podos-verify.service prints the line and powers off.
# The line goes to WORKDIR/RUNG.json. Needs root for container. QEMU is
# the static QEMU of a podos release (kernels/linux/boot/qemu.sh fetches
# it into WORKDIR/qemu), not the QEMU of the host.
#
# The line must show no systemd ordering cycle ("cycles" 0) on each rung,
# and on a machine rung no failed mount ("failed_mounts" 0) and a working
# /dev/pts ("devpts" true). BOOT_FIXTURE=cycle adds the two units of
# images/boot/fixtures (an ordering cycle) to the copy of the image: the
# check must then fail.
# Exit codes: 0 the line was printed and has no fault, 1 no line or a
# fault, 64 usage.
set -euo pipefail

[ $# -eq 5 ] || { echo "usage: $0 IMAGE.ext4 ARCH RUNG KERNEL WORKDIR" >&2; exit 64; }
img="$1" arch="$2" rung="$3" kernel="$4" dir="$5"
timeout_s="${BOOT_TIMEOUT:-900}"
fixture="${BOOT_FIXTURE:-}"
here="$(cd "$(dirname "$0")" && pwd)"
case "$fixture" in
'' | cycle) ;;
*) echo "boot/check.sh: unknown BOOT_FIXTURE $fixture (cycle)" >&2; exit 64 ;;
esac
mkdir -p "$dir"
log="$dir/$rung.log"
disk="$dir/$rung.ext4"

case "$arch" in
amd64) guest=x86_64 machine="-M pc" console=ttyS0 ;;
arm64) guest=aarch64 machine="-M virt" console=ttyAMA0 ;;
*) echo "boot/check.sh: unknown arch $arch" >&2; exit 64 ;;
esac

# add_fixture DISK: write the cycle fixture into the ext4 file DISK.
add_fixture() {
	local u cmds=""
	for u in podos-cycle-a.service podos-cycle-b.service; do
		cmds+="write $here/fixtures/$u /etc/systemd/system/$u"$'\n'
		cmds+="symlink /etc/systemd/system/multi-user.target.wants/$u /etc/systemd/system/$u"$'\n'
	done
	printf '%s' "$cmds" | debugfs -w -f - "$1" >/dev/null 2>&1
}

set +e
case "$rung" in
container)
	t="$dir/container-root"
	rm -rf "$t" && mkdir -p "$t"
	debugfs -R "rdump / $t" "$img" >/dev/null 2>&1
	if [ "$fixture" = cycle ]; then
		for u in podos-cycle-a.service podos-cycle-b.service; do
			cp "$here/fixtures/$u" "$t/etc/systemd/system/$u"
			ln -sf "/etc/systemd/system/$u" "$t/etc/systemd/system/multi-user.target.wants/$u"
		done
	fi
	timeout "$timeout_s" unshare --mount --pid --fork --mount-proc="$t/proc" \
		chroot "$t" /usr/lib/podos/verify >"$log" 2>"$dir/$rung.err"
	sed -i 's/^/PODOS-VERIFY /' "$log"
	rm -rf "$t"
	;;
tcg | kvm)
	qemu="$("$here/../../kernels/linux/boot/qemu.sh" "$guest" "$dir/qemu")" || exit 1
	cp --sparse=always "$img" "$disk"
	[ "$fixture" = cycle ] && add_fixture "$disk"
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
	[ "$fixture" = cycle ] && add_fixture "$disk"
	timeout "$timeout_s" "$kernel" mem=2G seccomp=never ubd0="$disk" root=/dev/ubda rw con0=fd:0,fd:1 con=null \
		podos.verify panic=-1 </dev/null >"$log" 2>&1
	rm -f "$disk"
	;;
*) echo "boot/check.sh: unknown rung $rung" >&2; exit 64 ;;
esac
rc=$?
set -e
line=$(tr -d '\r' <"$log" | grep -ao 'PODOS-VERIFY {.*}' | sed -n 1p | sed 's/^PODOS-VERIFY //') || true
if [ -z "$line" ]; then
	echo "boot/check.sh: $rung: no verify line (exit $rc); the last lines:" >&2
	tail -n 25 "$log" >&2
	exit 1
fi
printf '%s\n' "$line" >"$dir/$rung.json"
echo "boot/check.sh: $rung: $line"
# field NAME: the value of a number, boolean or string field of the line
# (verify writes no comma or brace inside a value of these fields).
field() { printf '%s' "$line" | grep -o "\"$1\":[^,}]*" | sed -n 1p | cut -d: -f2- | tr -d '"'; }
fault=""
[ "$(field cycles)" = 0 ] || fault="$fault; ordering cycles: $(field cycles)"
if [ "$rung" != container ]; then
	[ "$(field failed_mounts)" = 0 ] || fault="$fault; failed mounts: $(field failed_mounts)"
	[ "$(field devpts)" = true ] || fault="$fault; /dev/pts does not work (devpts $(field devpts))"
fi
if [ -n "$fault" ]; then
	echo "boot/check.sh: $rung: fail:${fault#;}" >&2
	exit 1
fi
