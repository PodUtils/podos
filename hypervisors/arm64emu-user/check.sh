#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check a build of arm64emu-user on a host of its architecture.
#
#   hypervisors/arm64emu-user/check.sh DIR ARCH
#
# DIR holds arm64emu-user-VERSION-linux-ARCH.tar.gz (build.sh). The archive
# holds ./bin/arm64chroot and the licence files; arm64chroot is static
# (scripts/check-static.sh) and reports the version of the program. Then
# arm64chroot runs the static arm64 qemu-img of a podos release
# (hypervisors/guest.sh) in a root directory, by the interpreter and by
# the JIT: the output of the workload must be the output of the qemu-img
# of the host.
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
. "$root/hypervisors/guest.sh"

a=$dir/arm64emu-user-$A64_VERSION-linux-$arch.tar.gz
[ -f "$a" ] || die "no asset $a"
want="./bin/arm64chroot ./share/licenses/arm64emu-user/LICENSE ./share/licenses/arm64emu-user/NOTICE "
[ "$(tar -tzf "$a" | grep -v '/$' | sort | tr '\n' ' ')" = "$want" ] || die "$a holds other members than $want"
tar -xzf "$a" -C "$work"
emu=$work/bin/arm64chroot
sh "$root/scripts/check-static.sh" "$emu" >/dev/null || die "arm64chroot is not static"
line=$("$emu" --version | head -1)
[ "$line" = "Version: ${A64_VERSION%%-*}" ] || die "arm64chroot reports '$line', not ${A64_VERSION%%-*}"
echo "check: arm64chroot: $line, static"

# The reference: qemu-img of this host. The guest: the arm64 qemu-img in
# the root directory of arm64chroot, at /bin/qemu-img, with /w as its
# working directory.
guest_fetch "$arch" "$work/host"
guest_fetch arm64 "$work/root"
mkdir "$work/ref" "$work/root/w"
guest_work "$work/ref" "$work/host/bin/qemu-img" >"$work/ref.out" || true
for mode in interpreter jit; do
	flag=
	[ "$mode" = jit ] && flag=-j
	rm -rf "$work/root/w" && mkdir "$work/root/w"
	# shellcheck disable=SC2086 # $flag is empty or one word
	guest_work "$work/root/w" "$emu" $flag -w /w "$work/root" /bin/qemu-img >"$work/$mode.out" || true
	guest_compare "arm64chroot ($mode)" "$work/ref.out" "$work/$mode.out"
	echo "check: arm64chroot ($mode) runs the arm64 qemu-img $GUEST_VERSION of $GUEST_RELEASE: the output of qemu-img on this host"
done
sed 's/^/check:   /' "$work/ref.out"
echo "check: arm64emu-user $A64_VERSION linux-$arch: pass"
