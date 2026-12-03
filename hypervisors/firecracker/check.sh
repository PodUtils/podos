#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check a build of Firecracker on a host of its architecture.
#
#   hypervisors/firecracker/check.sh DIR ARCH
#
# DIR holds firecracker-VERSION-linux-ARCH.tar.gz (build.sh). The archive
# holds ./bin/firecracker and ./bin/jailer; each is static
# (scripts/check-static.sh) and reports the version of pin.env. With a
# writable /dev/kvm on amd64, firecracker (--no-api, a config file) boots
# pvm-guest-vmlinux of the podos release FC_CHECK_RELEASE (checked by its
# SHA-256) with no root file system: the guest console must show the Linux
# banner and the panic on the missing root.
# Exit codes: 0 the build passes, 1 a check failed, 64 usage.
set -eu
[ "$#" -eq 2 ] || { echo "usage: check.sh DIR ARCH" >&2; exit 64; }
dir=$1 arch=$2
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
. "$here/pin.env"
die() { echo "check: $*" >&2; exit 1; }
case $arch in
amd64) m=x86_64 ;;
arm64) m=aarch64 ;;
*) echo "check: unknown arch $arch" >&2; exit 64 ;;
esac
[ "$(uname -m)" = "$m" ] || die "this host is $(uname -m), not $arch"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

a=$dir/firecracker-$FC_VERSION-linux-$arch.tar.gz
[ -f "$a" ] || die "no asset $a"
[ "$(tar -tzf "$a" | grep -v '/$' | sort | tr '\n' ' ')" = "./bin/firecracker ./bin/jailer " ] ||
	die "$a holds other members than ./bin/firecracker and ./bin/jailer"
tar -xzf "$a" -C "$work"
for b in firecracker jailer; do
	sh "$root/scripts/check-static.sh" "$work/bin/$b" >/dev/null || die "$b is not static"
	line=$("$work/bin/$b" --version 2>&1 | head -1)
	case $line in
	*" v$FC_VERSION") echo "check: $b: $line, static" ;;
	*) die "$b reports '$line', not v$FC_VERSION" ;;
	esac
done

if [ "$arch" = amd64 ] && [ -w /dev/kvm ]; then
	k=$work/vmlinux
	curl -qfsSL --retry 3 -o "$k" "https://github.com/PodUtils/podos/releases/download/$FC_CHECK_RELEASE/pvm-guest-vmlinux"
	echo "$FC_CHECK_KERNEL_SHA256  $k" | sha256sum -c --quiet - || die "pvm-guest-vmlinux has another SHA-256"
	cat >"$work/vm.json" <<EOF
{
  "boot-source": { "kernel_image_path": "$k", "boot_args": "console=ttyS0 panic=0 pci=off" },
  "drives": [],
  "machine-config": { "vcpu_count": 1, "mem_size_mib": 256 }
}
EOF
	rc=0
	timeout 30 "$work/bin/firecracker" --no-api --config-file "$work/vm.json" --level Error \
		</dev/null >"$work/console.log" 2>&1 || rc=$?
	grep -aq 'Linux version' "$work/console.log" && grep -aq 'Kernel panic' "$work/console.log" || {
		tail -n 30 "$work/console.log" >&2
		die "the guest did not boot to the root mount under firecracker (exit $rc)"
	}
	echo "check: firecracker booted pvm-guest-vmlinux of $FC_CHECK_RELEASE under KVM: $(grep -ao 'Linux version [^ ]*' "$work/console.log" | head -1)"
else
	echo "check: no writable /dev/kvm on this $arch host: no boot"
fi
echo "check: firecracker $FC_VERSION linux-$arch: pass"
