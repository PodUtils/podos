#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Test the optional Incus bundle on copies of the matching agent-box root
# and candidate image drop-in. Use a trusted uml-smp executable. No host
# network device, initrd, host filesystem export or host sysctl is used.
set -euo pipefail
[ "$#" = 4 ] || { echo "usage: $0 UML-SMP-KERNEL BASE.ext4 BUNDLE.erofs NEW_LOG" >&2; exit 64; }
kernel=$(realpath -e "$1"); base=$(realpath -e "$2"); bundle=$(realpath -e "$3"); log=$(realpath -m "$4")
here=$(cd "$(dirname "$0")" && pwd)
[ "$(uname -m)" = x86_64 ] && [ -x "$kernel" ] && [ -f "$base" ] && [ -f "$bundle" ] ||
	{ echo "need x86_64, an executable kernel, a base and a bundle" >&2; exit 64; }
# Never run debugfs on a release image or overwrite a previous test log.
( set -o noclobber; : >"$log" ) || { echo "use a new log path" >&2; exit 64; }
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir home tmp
ln -s "$bundle" bundle.erofs
cp --sparse=always --reflink=auto "$base" root.ext4
cp "$here/uml-guest-test.sh" guest-test
cp "$here/../files/agent/etc/systemd/system/docker.service.d/podos-incus.conf" incus-dropin
cat >unit <<'UNIT'
[Unit]
Description=Qualify the Incus layer in a disposable PodOS guest
After=multi-user.target

[Service]
Type=oneshot
TimeoutStartSec=640
StandardOutput=journal+console
StandardError=journal+console
ExecStart=/usr/local/sbin/podos-incus-uml

[Install]
WantedBy=multi-user.target
UNIT
# Inject the candidate source on a disposable copy, so an older base can
# test the exact service drop-in of this checkout. Verify its bytes too.
d=/etc/systemd/system/docker.service.d
debugfs -w -f - root.ext4 >debugfs.log 2>&1 <<CMDS
write guest-test /usr/local/sbin/podos-incus-uml
sif /usr/local/sbin/podos-incus-uml mode 0100755
write unit /etc/systemd/system/podos-incus-uml.service
symlink /etc/systemd/system/multi-user.target.wants/podos-incus-uml.service /etc/systemd/system/podos-incus-uml.service
mkdir $d
rm $d/podos-incus.conf
write incus-dropin $d/podos-incus.conf
dump $d/podos-incus.conf readback
CMDS
cmp incus-dropin readback
debugfs -R 'stat /usr/local/sbin/podos-incus-uml' root.ext4 2>/dev/null | grep -F 'Mode:  0755'
export HOME="$work/home" TMPDIR="$work/tmp"
rc=0
timeout -k 10s 660s "$kernel" mem=2G ncpus=2 seccomp=on ubd0=root.ext4 ubd1r=bundle.erofs \
	root=/dev/ubda rw con0=fd:0,fd:1 con=null console=tty0 panic=-1 podos.incus_qualify=1 \
	systemd.mask=podos-swapfile.service systemd.mask=systemd-networkd-wait-online.service \
	systemd.mask=systemd-time-wait-sync.service </dev/null >"$log" 2>&1 || rc=$?
tr -d '\r' <"$log" | grep -a 'PODOS-INCUS-UML' || :
[ "$rc" = 0 ] && grep -aq 'UML userspace mode: seccomp, ncpus 2' "$log" &&
	tr -d '\r' <"$log" | grep -a 'PODOS-INCUS-UML RESULT 0$' >/dev/null &&
	grep -aq 'reboot: Power down' "$log"
