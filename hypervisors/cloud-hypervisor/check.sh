#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check a build of Cloud Hypervisor on a host of its architecture.
#
#   hypervisors/cloud-hypervisor/check.sh DIR ARCH
#
# DIR holds cloud-hypervisor-VERSION-linux-ARCH.tar.gz (build.sh). The
# archive holds ./bin/cloud-hypervisor and ./bin/ch-remote; each is static
# (scripts/check-static.sh) and reports the version of pin.env. With a
# writable /dev/kvm on amd64, cloud-hypervisor boots pvm-guest-vmlinux of
# the podos release CH_CHECK_RELEASE (checked by its SHA-256) with no root
# file system: the guest console must show the Linux banner and the panic
# on the missing root, which proves a full kernel boot under the VMM.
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

a=$dir/cloud-hypervisor-$CH_VERSION-linux-$arch.tar.gz
[ -f "$a" ] || die "no asset $a"
[ "$(tar -tzf "$a" | grep -v '/$' | sort | tr '\n' ' ')" = "./bin/ch-remote ./bin/cloud-hypervisor " ] ||
	die "$a holds other members than ./bin/cloud-hypervisor and ./bin/ch-remote"
tar -xzf "$a" -C "$work"
for b in cloud-hypervisor ch-remote; do
	sh "$root/scripts/check-static.sh" "$work/bin/$b" >/dev/null || die "$b is not static"
	line=$("$work/bin/$b" --version 2>&1 | head -1)
	[ "$line" = "$b v$CH_VERSION" ] || die "$b reports '$line', not v$CH_VERSION"
	echo "check: $b: $line, static"
done

if [ "$arch" = amd64 ] && [ -w /dev/kvm ]; then
	k=$work/vmlinux
	curl -qfsSL --retry 3 -o "$k" "https://github.com/PodUtils/podos/releases/download/$CH_CHECK_RELEASE/pvm-guest-vmlinux"
	echo "$CH_CHECK_KERNEL_SHA256  $k" | sha256sum -c --quiet - || die "pvm-guest-vmlinux has another SHA-256"
	rc=0
	timeout 30 "$work/bin/cloud-hypervisor" --kernel "$k" --cmdline "console=ttyS0 panic=0" \
		--cpus boot=1 --memory size=256M --serial tty --console off </dev/null >"$work/console.log" 2>&1 || rc=$?
	grep -aq 'Linux version' "$work/console.log" && grep -aq 'Kernel panic' "$work/console.log" || {
		tail -n 30 "$work/console.log" >&2
		die "the guest did not boot to the root mount under cloud-hypervisor (exit $rc)"
	}
	echo "check: cloud-hypervisor booted pvm-guest-vmlinux of $CH_CHECK_RELEASE under KVM: $(grep -ao 'Linux version [^ ]*' "$work/console.log" | head -1)"
else
	echo "check: no writable /dev/kvm on this $arch host: no boot"
fi
echo "check: cloud-hypervisor $CH_VERSION linux-$arch: pass"
