#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check a build of r64m on an arm64 host.
#
#   hypervisors/r64m/check.sh DIR arm64
#
# DIR holds r64m-VERSION-linux-arm64.tar.gz (build.sh). The archive holds
# ./bin/r64m and its licence; r64m is static (scripts/check-static.sh).
# Then r64m runs the static x86-64 qemu-img of a podos release
# (hypervisors/guest.sh), by its interpreter and by its JIT: the output of
# the workload must be the output of the arm64 qemu-img on this host.
# On a host of another architecture, R64M_CHECK_EMULATOR names a static
# qemu-aarch64 that runs r64m and the reference (a proof of the build only,
# not of a host).
# Exit codes: 0 the build passes, 1 a check failed, 64 usage.
set -eu
[ "$#" -eq 2 ] || { echo "usage: check.sh DIR arm64" >&2; exit 64; }
dir=$1 arch=$2
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
. "$here/pin.env"
die() { echo "check: $*" >&2; exit 1; }
[ "$arch" = arm64 ] || { echo "check: r64m is for arm64 hosts only, not $arch" >&2; exit 64; }
qa=${R64M_CHECK_EMULATOR:-}
if [ -n "$qa" ]; then
	[ -x "$qa" ] || die "R64M_CHECK_EMULATOR: no program $qa"
	echo "check: arm64 programs run under $qa on this $(uname -m) host"
else
	[ "$(uname -m)" = aarch64 ] || die "this host is $(uname -m), not arm64"
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
. "$root/hypervisors/guest.sh"

a=$dir/r64m-$R64M_VERSION-linux-arm64.tar.gz
[ -f "$a" ] || die "no asset $a"
want="./bin/r64m ./share/licenses/r64m/LICENSE "
[ "$(tar -tzf "$a" | grep -v '/$' | sort | tr '\n' ' ')" = "$want" ] || die "$a holds other members than $want"
tar -xzf "$a" -C "$work"
sh "$root/scripts/check-static.sh" "$work/bin/r64m" >/dev/null || die "r64m is not static"
echo "check: r64m: static"

guest_fetch arm64 "$work/host"
guest_fetch amd64 "$work/guest"
mkdir "$work/ref"
# shellcheck disable=SC2086 # $qa is empty or one path
guest_work "$work/ref" $qa "$work/host/bin/qemu-img" >"$work/ref.out" || true
for mode in interpret jit; do
	flag=--jit
	[ "$mode" = interpret ] && flag=--interpret
	rm -rf "${work:?}/run" && mkdir "$work/run"
	# shellcheck disable=SC2086 # $qa is empty or one path
	guest_work "$work/run" $qa "$work/bin/r64m" --quiet "$flag" "$work/guest/bin/qemu-img" >"$work/$mode.out" || true
	guest_compare "r64m ($mode)" "$work/ref.out" "$work/$mode.out"
	echo "check: r64m ($mode) runs the x86-64 qemu-img $GUEST_VERSION of $GUEST_RELEASE: the output of qemu-img on this host"
done
sed 's/^/check:   /' "$work/ref.out"
echo "check: r64m $R64M_VERSION linux-arm64: pass"
