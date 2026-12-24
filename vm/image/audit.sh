#!/bin/bash
# SPDX-License-Identifier: 0BSD
# Does the root of a public image hold something of one machine or person?
#
#   vm/image/audit.sh TREE
#
# The packages are public, so it looks at each file that no package brought,
# and at each file that the build changed. Needs root, dpkg and acl.
# AUDIT_WORDS names a file with words (one on each line) that must not
# occur: names and hosts. It is not part of this repository.
# Exit codes: 0 clean, 1 a finding, 64 usage.
set -uo pipefail
[ $# -eq 1 ] && [ -d "$1/etc" ] || { echo "usage: $0 TREE" >&2; exit 64; }
cd "$1" || exit 64
w=$(mktemp -d)
trap 'rm -rf "${w:?}"' EXIT
n=0
bad() { echo "audit: $*"; n=$((n + 1)); }

# What each machine makes for itself, and the traces of a build.
for p in etc/ssh/ssh_host_* root/.ssh/* home/*/.ssh/* var/lib/tailscale/* var/lib/dbus/machine-id var/lib/systemd/random-seed \
	var/lib/systemd/credential.secret etc/hostid etc/docker/key.json var/lib/docker/* var/lib/containerd/* var/lib/cloud/* \
	etc/ssl/private/* root/.*_history home/*/.*_history root/.docker root/.gnupg root/.npm root/.config root/.netrc home/*/.config \
	var/lib/systemd/timesync/clock var/log/journal/* var/lib/snapd/state.json etc/apt/auth.conf etc/apt/auth.conf.d/* \
	etc/iscsi/initiatorname.iscsi; do
	{ [ ! -e "$p" ] && [ ! -L "$p" ]; } || bad "/$p exists"
done
# An ender of programs looks at MemAvailable. In this VM that is what the host
# has left, so it ends one program after the other for memory of others.
for p in earlyoom systemd-oomd nohang oomd rclone; do
	r=$(find usr etc opt -xdev \( -name "$p" -o -name "$p.service" \) 2>/dev/null | sed -n 1p)
	[ -z "$r" ] || bad "/$r: $p does not belong in this image"
done
[ "$(stat -c '%a %u %g %F' usr/sbin/mount.hostfs 2>&1)" = "755 0 0 regular file" ] || bad "/usr/sbin/mount.hostfs is not a program of root with mode 755"
[ ! -s etc/machine-id ] || bad "/etc/machine-id is set"
[ "$(cat etc/hostname)" = ubuntu-vm ] || bad "/etc/hostname is $(cat etc/hostname)"
[ "$(readlink etc/resolv.conf)" = ../run/systemd/resolve/stub-resolv.conf ] || bad "/etc/resolv.conf is of the build host"
! grep -vE '^(127\.0\.0\.1 localhost|(::1|f[ef][0-9a-f:]+) ip6-[a-z0-9 -]*|)$' etc/hosts || bad "/etc/hosts has more than localhost"
! awk -F: '$2 !~ /^[!*]/ { print $1 }' etc/shadow | grep . || bad "a password in /etc/shadow"
! find var/log -type f -size +0 | grep . || bad "logs"
! find run tmp var/tmp -mindepth 1 | grep . || bad "leftovers of the build"
r=$(getfacl -R -s -p . 2>"$w/acl" | sed -n 's/^# file: //p')
[ -z "$r" ] && [ ! -s "$w/acl" ] || bad "access control lists: $r $(head -n 3 "$w/acl")"

# The files that no package brought, or that are not as it brought them.
sed -E 's#^/(bin|sbin|lib|lib64)/#/usr/\1/#' var/lib/dpkg/info/*.list | LC_ALL=C sort -u >"$w/owned"
find . -xdev -type f -printf '/%P\n' | LC_ALL=C sort -u >"$w/all"
LC_ALL=C comm -13 "$w/owned" "$w/all" >"$w/look"
dpkg --root="$PWD" --verify 2>/dev/null | sed -n 's/^..5...... c\{0,1\} *//p' >>"$w/look"
# Caches of packages' files hold pieces of keys in tables of file types.
grep -vE '\.pyc$|^/usr/share/mime/|^/usr/lib/udev/hwdb\.bin$' "$w/look" | sed 's#^/#./#' | tr '\n' '\0' >"$w/look0"
look() {
	local what=$1 r
	shift
	r=$(xargs -0 grep "$@" <"$w/look0" 2>/dev/null)
	[ -z "$r" ] || bad "$what: $r"
}
look "a key or a token" -laE -- '(BEGIN [A-Z ]*PRIVATE KEY|tskey-[a-z]|gh[pousr]_[A-Za-z0-9]{30}|github_pat_|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30}|xox[bp]-[0-9])'
look "a tailnet address" -IlE -- '(^|[^0-9.])100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}([^0-9.]|$)|[a-z0-9-]+\.ts\.net'
if [ -n "${AUDIT_WORDS:-}" ]; then
	tr -d '\r' <"$AUDIT_WORDS" | grep . >"$w/words"
	look "a word of AUDIT_WORDS" -laiFf "$w/words"
fi
[ -z "${AUDIT_LIST:-}" ] || cp "$w/look" "$AUDIT_LIST"
echo "audit: $(wc -l <"$w/all") files, $(wc -l <"$w/look") made or changed by the build, $n findings"
[ "$(wc -l <"$w/look")" -gt 20 ] || { echo "audit: too few files to look at: the audit itself is broken"; exit 1; }
[ "$n" = 0 ]
