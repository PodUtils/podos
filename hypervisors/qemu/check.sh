#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check the assets of a build of the static QEMU on the host that built
# them (ported from pkgs/qemu/check.sh of PodUtils/static-pkgs).
#
#   hypervisors/qemu/check.sh DIST RELEASE ARCH
#
# For each binary archive (each target of PKG_TARGETS, and qemu-img): the
# one member ./bin/NAME, a static ELF (scripts/check-static.sh), the version
# of pin.env in --version. The emulator of the host advertises KVM. The
# firmware of the data archive boots: each system emulator runs with
# bin/../share/qemu and no -L until the time limit, and a missing firmware
# stops it at once. The user-mode emulator of the host runs the static
# qemu-img and a program with many threads (thread-check.sh).
# qemu-system-x86_64 boots a guest with host-loopback=off, =on
# and with no option (loopback-check.sh, on amd64 hosts). Each copyleft
# file of the link has its source asset in DIST/../source (linked.py).
# Exit codes: 0 the assets pass, 1 a check failed, 64 usage.
set -eu
[ "$#" -eq 3 ] || { echo "usage: check.sh DIST RELEASE ARCH" >&2; exit 64; }
dist=$1 release=$2 arch=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
# A variant (build.sh) passes its PKG_NAME and PKG_TARGETS; pin.env gives
# the rest.
v_name=${PKG_NAME:-} v_targets=${PKG_TARGETS:-}
. "$here/pin.env"
PKG_NAME=${v_name:-$PKG_NAME} PKG_TARGETS=${v_targets:-$PKG_TARGETS}
export PKG_NAME
version_re=$(echo "$PKG_VERSION" | sed 's/\./\\./g')
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
die() { echo "check: $*" >&2; exit 1; }

names=$(echo "$PKG_TARGETS" | tr , '\n' | sed -n \
	-e 's/^\(.*\)-softmmu$/qemu-system-\1/p' -e 's/^\(.*\)-linux-user$/qemu-\1/p')
[ "$(echo "$names" | wc -l)" = "$(echo "$PKG_TARGETS" | tr , '\n' | wc -l)" ] ||
	die "a target of PKG_TARGETS is not NAME-softmmu or NAME-linux-user"
tools=qemu-img
[ "$PKG_NAME" != qemu ] || tools="$tools qemu-storage-daemon qemu-nbd"
for name in $names $tools; do
	a=$dist/$name-$release-linux-$arch.tar.gz
	[ -f "$a" ] || die "no asset $a"
	members=$(tar -tzf "$a" | grep -v '/$')
	[ "$members" = "./bin/$name" ] || die "$a holds $members, not ./bin/$name"
	tar -xzf "$a" -C "$work"
	sh "$root/scripts/check-static.sh" "$work/bin/$name" >/dev/null || die "$name is not static"
	sh "$here/tool-version.sh" "$work/bin/$name" "$PKG_VERSION" || die "wrong version of $name"
done

if [ "$PKG_NAME" = qemu ]; then
	for name in qemu-nbd qemu-storage-daemon; do
		re=${READELF:-readelf}
		"$re" -h "$work/bin/$name" | grep -Eq 'Type:[[:space:]]+DYN' || die "$name is not PIE"
		if "$re" -SW "$work/bin/$name" | grep -q '[.]symtab[[:space:]]'; then die "$name is not stripped"; fi
	done
	timeout 60 python3 -I "$here/storage-check.py" "$work/bin" || die "disk export check failed"
fi

data=$dist/qemu-data-$release-linux-$arch.tar.gz
[ -f "$data" ] || die "no asset $data"
tar -xzf "$data" -C "$work"
has() { [ -x "$work/bin/$1" ]; }
# The firmware of each system emulator of the build.
fw=""
has qemu-system-x86_64 && fw="$fw bios-256k.bin qboot.rom edk2-x86_64-code.fd kvmvapic.bin efi-e1000e.rom"
has qemu-system-aarch64 && fw="$fw edk2-aarch64-code.fd"
has qemu-system-riscv64 && fw="$fw opensbi-riscv64-generic-fw_dynamic.bin"
has qemu-system-loongarch64 && fw="$fw edk2-loongarch64-code.fd"
has qemu-system-ppc64 && fw="$fw slof.bin skiboot.lid"
has qemu-system-s390x && fw="$fw s390-ccw.img"
for f in $fw; do
	[ -s "$work/share/qemu/$f" ] || die "$data has no share/qemu/$f"
done
# Each file that a firmware descriptor names is in the archive.
for f in $(sed -n 's#.*"filename": ".*/\([^/"]*\)".*#\1#p' "$work"/share/qemu/firmware/*.json | sort -u); do
	[ -s "$work/share/qemu/$f" ] || die "a descriptor of share/qemu/firmware names $f, and $data has no such file"
done
if tar -tzf "$data" | grep -v '^\./share/qemu' | grep -v '^\./$' | grep -v '^\./share/$'; then
	die "$data holds files out of ./share/qemu"
fi

case $arch in
amd64) native=qemu-system-x86_64 user=qemu-x86_64 ;;
arm64) native=qemu-system-aarch64 user=qemu-aarch64 ;;
*) die "no host $arch" ;;
esac
if has "$native"; then
	# Since 11.2 the list marks an accelerator that is a security boundary.
	"$work/bin/$native" -accel help | grep -Eqx 'kvm( \(secure\))?' || die "$native does not advertise kvm"
	echo "check: $native advertises kvm"
fi
if has "$user"; then
	line=$("$work/bin/$user" "$work/bin/qemu-img" --version | head -1)
	echo "$line" | grep -Eq "version $version_re([^0-9.]|\$)" || die "$user runs qemu-img with the output '$line'"
	echo "check: $user runs qemu-img: $line"
	tar -xJf "$dist/../source/qemu-$PKG_VERSION.tar.xz" -C "$work" "qemu-$PKG_VERSION/tests/tcg/multiarch"
	sh "$here/thread-check.sh" "$work/bin/$user" "$work/qemu-$PKG_VERSION/tests/tcg/multiarch" || die "guest threads fail"
fi

# Run until the time limit: exit 124 is the pass.
boots() {
	has "${1##*/}" || return 0
	rc=0
	timeout 10 "$@" -display none -nodefaults -serial none -monitor none -m 1G \
		-accel tcg >"$work/boot.log" 2>&1 || rc=$?
	[ "$rc" = 124 ] || { cat "$work/boot.log" >&2; die "$* stopped with exit $rc before the time limit"; }
	echo "check: boots: $*" | sed "s#$work/bin/##"
}
boots "$work/bin/qemu-system-x86_64" -machine q35
boots "$work/bin/qemu-system-x86_64" -machine q35 -bios qboot.rom
# The edk2 firmware makes its variables in a copy of the store of its
# descriptor: wait for the first write, 120 s at most.
if has qemu-system-x86_64; then
	cp "$work/share/qemu/edk2-i386-vars.fd" "$work/vars.fd"
	timeout 120 "$work/bin/qemu-system-x86_64" -machine q35 -display none -nodefaults -serial none -monitor none \
		-drive "if=pflash,format=raw,readonly=on,file=$work/share/qemu/edk2-x86_64-code.fd" \
		-drive "if=pflash,format=raw,file=$work/vars.fd" -m 1G -accel tcg >"$work/boot.log" 2>&1 &
	uefi=$!
	while kill -0 "$uefi" 2>/dev/null && cmp -s "$work/share/qemu/edk2-i386-vars.fd" "$work/vars.fd"; do sleep 1; done
	kill "$uefi" 2>/dev/null || true
	wait "$uefi" 2>/dev/null || true
	if cmp -s "$work/share/qemu/edk2-i386-vars.fd" "$work/vars.fd"; then
		cat "$work/boot.log" >&2
		die "the x86_64 edk2 firmware wrote no variable"
	fi
	echo "check: the x86_64 edk2 firmware writes its variable store"
fi
boots "$work/bin/qemu-system-aarch64" -machine virt -cpu max -bios edk2-aarch64-code.fd
boots "$work/bin/qemu-system-riscv64" -machine virt
boots "$work/bin/qemu-system-loongarch64" -machine virt -bios edk2-loongarch64-code.fd
boots "$work/bin/qemu-system-ppc64" -machine pseries
# s390-ccw.img finds no boot device and stops the CPU: pause, do not exit.
boots "$work/bin/qemu-system-s390x" -machine s390-ccw-virtio -action panic=pause
# The option host-loopback of -netdev user (patch 0002): a guest boots.
if has qemu-system-x86_64; then
	sh "$here/loopback-check.sh" "$dist" "$release" "$arch"
fi
python3 -I "$here/linked.py" "$here/pin.env" "$dist/$PKG_NAME-$release-linux-$arch.linked.txt" "$dist/../source"
echo "check: $PKG_NAME $release linux-$arch: the assets pass"
