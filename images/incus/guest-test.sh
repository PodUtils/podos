#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The guest half of the KVM test of the Incus profile (kvm-test.sh writes
# it into a copy of the base image, never into a release image). It mounts
# the bundle disk read-only, runs the negative cases on a clean guest, then
# install, check and canary. Each result is one "PODOS-INCUS" line on the
# console; the last line is "PODOS-INCUS-RESULT pass" or "... fail".
set -u
export LC_ALL=C
dev="${1:-/dev/vdb}"
m=/run/podos-incus-bundle
b="$m/podos-incus"
n=/var/tmp/podos-incus-neg/podos-incus
fail=0
out() { echo "PODOS-INCUS $*"; }

mkdir -p "$m"
if ! mount -t erofs -o ro "$dev" "$m" 2>/dev/null; then
	out "mount: cannot mount $dev as erofs"
	echo "PODOS-INCUS-RESULT fail"
	exit 0
fi
out "guest: $(uname -r) $(cat /etc/podos-image) $(dpkg --print-architecture); links: $(ls /sys/class/net | tr '\n' ' ')"
out "dpkg before: incus-base $(dpkg-query -W -f '${db:Status-Abbrev}' incus-base 2>/dev/null || echo not-installed)"

# expect NAME RC COMMAND...: run COMMAND, require exit code RC.
expect() {
	local name="$1" want="$2" rc o
	shift 2
	o="$("$@" 2>&1)"
	rc=$?
	if [ "$rc" = "$want" ]; then out "case $name: pass: exit $rc: $(printf '%s' "$o" | tail -n 1)"
	else out "case $name: FAIL: exit $rc (want $want): $(printf '%s' "$o" | tail -n 3 | tr '\n' ' ')"; fail=1; fi
}
# fresh: a writable copy of the bundle for one negative case.
fresh() { rm -rf "${n%/*}" && mkdir -p "${n%/*}" && cp -a "$b" "$n"; }
# setsum PATH: write the new SHA-256 of PATH into the copy of the MANIFEST.
setsum() {
	local h
	h="$(sha256sum <"$n/$1" | cut -c1-64)"
	awk -v f="$1" -v h="$h" '$1 == "deb" && $7 == f { $6 = h } { print }' "$n/MANIFEST" >"$n/M" && mv "$n/M" "$n/MANIFEST"
}
deb() { awk -v p="$1" '$1 == "deb" && $2 == p { print $7 }' "$b/MANIFEST"; }

# The negative cases: each must fail with its code and change nothing.
expect no-bundle 10 "$b/incus-offline" verify /nonexistent
fresh; rm -rf "$n/index"
expect no-index 10 "$b/incus-offline" verify "$n"
fresh; sed -i 's/^Origin: Debian/Origin: Debiam/' "$n/index/trixie/InRelease"
h="$(sha256sum <"$n/index/trixie/InRelease" | cut -c1-64)"
awk -v h="$h" '$1 == "index" && $2 == "trixie" { $3 = h } { print }' "$n/MANIFEST" >"$n/M" && mv "$n/M" "$n/MANIFEST"
expect bad-signature 10 "$b/incus-offline" verify "$n"
f="$(deb incus-base)"
fresh; printf 'X' | dd of="$n/$f" bs=1 seek=4096 conv=notrunc status=none
expect bad-digest 11 "$b/incus-offline" verify "$n"
fresh; printf 'X' | dd of="$n/$f" bs=1 seek=4096 conv=notrunc status=none; setsum "$f"
expect bad-digest-unsigned 11 "$b/incus-offline" verify "$n"
other=arm64; [ "$(dpkg --print-architecture)" = arm64 ] && other=amd64
fresh; sed -i "s/^arch .*/arch $other/" "$n/MANIFEST"
expect wrong-arch 12 "$b/incus-offline" verify "$n"
fresh; sed -i 's/^image .*/image host/' "$n/MANIFEST"
expect wrong-image 12 "$b/incus-offline" verify "$n"
fresh; sed -i 's/^base-packages-sha256 .*/base-packages-sha256 0000000000000000000000000000000000000000000000000000000000000000/' "$n/MANIFEST"
expect wrong-base 12 "$b/incus-offline" verify "$n"
fresh; rm -f "$n/$(deb libraft0)"
expect missing-package 13 "$b/incus-offline" install "$n"
rm -rf "${n%/*}"
out "after the negative cases: incus-base $(dpkg-query -W -f '${db:Status-Abbrev}' incus-base 2>/dev/null || echo not-installed); links: $(ls /sys/class/net | tr '\n' ' '); audit: '$(dpkg --audit 2>&1)'"

# The positive cases.
expect verify 0 "$b/incus-offline" verify
o="$("$b/incus-offline" install 2>&1)"; rc=$?
while IFS= read -r l; do out "install: $l"; done <<<"$o"
[ "$rc" = 0 ] || { out "case install: FAIL: exit $rc"; fail=1; }
o="$("$b/incus-offline" check 2>&1)"; rc=$?
out "check: $o"
[ "$rc" = 0 ] || { out "case check: FAIL: exit $rc"; fail=1; }
o="$("$b/incus-offline" canary 2>&1)"; rc=$?
while IFS= read -r l; do out "canary: $l"; done <<<"$o"
[ "$rc" = 0 ] || { out "case canary: FAIL: exit $rc"; fail=1; }
mapfile -t pk < <(awk '$1 == "deb" { print $2 }' "$b/MANIFEST")
out "closure: $(dpkg-query -W -f '${Package}=${Version} ' "${pk[@]}")"
out "audit: '$(dpkg --audit 2>&1)'; tcp listeners: $(ss -Hltn 2>/dev/null | awk '{ print $4 }' | tr '\n' ' ')"
out "links after: $(ls /sys/class/net | tr '\n' ' '); subuid: $(grep '^root:' /etc/subuid 2>/dev/null)"
expect reinstall 0 "$b/incus-offline" install
umount "$m"
if [ "$fail" = 0 ]; then echo "PODOS-INCUS-RESULT pass"; else echo "PODOS-INCUS-RESULT fail"; fi
exit 0
