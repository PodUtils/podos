#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The smoke test of a variant in a booted box: boot a copy of its image under
# User-Mode Linux with no network, and run images/boot/VARIANTsmoke.sh in it.
#
#   images/boot/smoke-uml.sh browser|dind KERNEL IMAGE.ext4 WORKDIR
#
# KERNEL is uml-smp-linux. Needs e2fsprogs, no root. The log is
# WORKDIR/smoke-uml.log. Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail

case "${1:-}" in
browser) run="su - agent -c \"sh /usr/local/sbin/podos-smoke\"" ;;
dind) run="sh /usr/local/sbin/podos-smoke" ;;
*) run="" ;;
esac
[ $# -eq 4 ] && [ -n "$run" ] && [ -x "$2" ] && [ -f "$3" ] || { echo "usage: $0 browser|dind KERNEL IMAGE.ext4 WORKDIR" >&2; exit 64; }
variant=$1 kernel=$(realpath "$2") img=$(realpath "$3")
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$4"
dir=$(realpath "$4")
disk="$dir/smoke-uml.ext4" log="$dir/smoke-uml.log"
trap 'rm -f "$disk" "$dir/smoke.unit"' EXIT
cp --sparse=always "$img" "$disk"
cat >"$dir/smoke.unit" <<U
[Unit]
Description=The smoke test of this box
After=multi-user.target docker.service

[Service]
Type=oneshot
TimeoutStartSec=800
StandardOutput=journal+console
StandardError=journal+console
ExecStart=-/bin/sh -c 'if $run; then echo PODOS-SMOKE PASS; else echo PODOS-SMOKE FAIL; fi'
ExecStart=/usr/bin/systemctl --no-block poweroff

[Install]
WantedBy=multi-user.target
U
debugfs -w -f - "$disk" >"$dir/debugfs.log" 2>&1 <<C
write $here/${variant}smoke.sh /usr/local/sbin/podos-smoke
sif /usr/local/sbin/podos-smoke mode 0100755
write $dir/smoke.unit /etc/systemd/system/podos-smoke-test.service
symlink /etc/systemd/system/multi-user.target.wants/podos-smoke-test.service /etc/systemd/system/podos-smoke-test.service
C
rc=0
timeout -k 10 "${BOOT_TIMEOUT:-900}" "$kernel" mem=2G ncpus=2 seccomp=on ubd0="$disk" root=/dev/ubda rw con0=fd:0,fd:1 con=null \
	console=tty0 panic=-1 systemd.mask=systemd-networkd-wait-online.service </dev/null >"$log" 2>&1 || rc=$?
tr -d '\r' <"$log" | grep -aE '(dind|browser)smoke|podos-docker:|done as|chromium:|PODOS-SMOKE' || true
grep -aq 'PODOS-SMOKE PASS' "$log" || { echo "smoke-uml.sh: fail (exit $rc), the log is $log" >&2; exit 1; }
echo "smoke-uml.sh: $variant: pass"
