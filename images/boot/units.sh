#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The unit check of an image root: run the systemd-analyze of the image
# (`verify default.target`, in a chroot) as root and as the user 1000 (or
# nobody), and fail on each ordering cycle. systemd breaks a cycle at boot
# by a dropped job (GitHub #21: tmp.mount), so a cycle is a defect even
# when the boot continues.
#
#   images/boot/units.sh ROOT              check the units of ROOT
#   images/boot/units.sh --self-test ROOT  add the cycle fixture of
#                                          images/boot/fixtures; the check
#                                          must find the cycle
#
# ROOT is an extracted image tree. The check does not change ROOT: the
# fixture goes to a tmpfs on ROOT/run in a private mount namespace. Needs
# root (unshare, chroot).
# Exit codes: 0 no cycle (self-test: the cycle was found), 1 a cycle or a
# fault (self-test: the cycle was not found), 64 usage.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
selftest=0
[ "${1:-}" = --self-test ] && { selftest=1; shift; }
[ $# -eq 1 ] && [ -d "$1/usr/lib/systemd/system" ] || {
	echo "usage: $0 [--self-test] ROOT (ROOT holds usr/lib/systemd/system)" >&2
	exit 64
}
root=$(cd "$1" && pwd -P)
[ "$(id -u)" = 0 ] || { echo "units.sh: needs root (unshare, chroot)" >&2; exit 64; }
user=$(awk -F: '$3 == 1000 { print "1000:" $4; exit }' "$root/etc/passwd")
[ -n "$user" ] || user=65534:65534
out=$(mktemp)
trap 'rm -f "$out"' EXIT

# In the namespace: proc for the chroot, a tmpfs on /run (the runtime unit
# directory of systemd), and the fixture when asked. Each line of the
# output of systemd-analyze gets the prefix of its user.
# shellcheck disable=SC2016
unshare --mount --pid --fork --mount-proc="$root/proc" /bin/sh -c '
	root=$1 fixture=$2 user=$3
	mount -t tmpfs -o mode=755 tmpfs "$root/run"
	if [ "$fixture" = 1 ]; then
		d="$root/run/systemd/system"
		mkdir -p "$d/multi-user.target.wants"
		for u in podos-cycle-a.service podos-cycle-b.service; do
			cp "$4/$u" "$d/$u"
			ln -s "../$u" "$d/multi-user.target.wants/$u"
		done
	fi
	chroot "$root" systemd-analyze verify --man=no default.target 2>&1 | sed "s/^/root: /"
	echo "root: rc $(chroot "$root" systemd-analyze verify --man=no default.target >/dev/null 2>&1; echo $?)"
	chroot --userspec="$user" "$root" systemd-analyze verify --man=no default.target 2>&1 | sed "s/^/$user: /"
	echo "$user: rc $(chroot --userspec="$user" "$root" systemd-analyze verify --man=no default.target >/dev/null 2>&1; echo $?)"
' - "$root" "$selftest" "$user" "$here/fixtures" >"$out" 2>&1 || {
	cat "$out" >&2
	echo "units.sh: the namespace of the check failed" >&2
	exit 1
}
cycles=$(grep -c 'Found ordering cycle' "$out" || true)
rcs=$(sed -n 's/^\([^ ]*\): rc \([0-9]*\)$/\1 \2/p' "$out" | paste -sd, -)
grep -v -E ': rc [0-9]+$' "$out" | sed 's/^/units.sh: /' >&2 || true
if [ "$selftest" = 1 ]; then
	if [ "$cycles" -gt 0 ]; then
		echo "units.sh: self-test: pass (the fixture gives $cycles cycles)"
		exit 0
	fi
	echo "units.sh: self-test: fail: the fixture cycle was not found" >&2
	exit 1
fi
if [ "$cycles" -gt 0 ]; then
	echo "units.sh: fail: $cycles ordering cycles (exit codes $rcs)" >&2
	exit 1
fi
echo "units.sh: pass: no ordering cycle (exit codes $rcs)"
