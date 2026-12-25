#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# How fast small commits are on the disk of a UML guest (T-221): a measurement, no check.
#
#   kernels/linux/boot/diskspeed.sh DISK DIR ROUNDS KERNEL...
#
# DISK: the image ubuntu-vm-amd64.ext4 of a release, unpacked. DIR: where the
# disk of the guest lies: its file system matters most. Each round boots each kernel one
# time, in turns, and the medians come at the end, with their ratio to the first
# kernel. The machine must be quiet. NCPUS (default 4), BARRIER (default 0: a flush of the
# guest does not wait for the disk of the host).
# It needs debugfs. Exit codes: 0 done, 1 a boot gave no numbers, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 DISK DIR ROUNDS KERNEL..." >&2; exit 64; }
disk="$1" dir="$2/diskspeed.$$" rounds="$3"
shift 3
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$dir/run"
trap 'rm -rf "$dir"' EXIT
cp --sparse=always "$disk" "$dir/disk" && truncate -s 8G "$dir/disk"
cat >"$dir/go.sh" <<'G'
#!/bin/bash
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t tmpfs t /tmp; mkdir -p /dev/shm /root/b; mount -t tmpfs t /dev/shm
echo 209715200 >/proc/sys/vm/dirty_bytes; echo 52428800 >/proc/sys/vm/dirty_background_bytes
python3 /root/diskspeed.py /root/b 3 >/dev/console 2>&1
sync; mount -o remount,ro /; echo o >/proc/sysrq-trigger; sleep 9
G
for f in "$dir/go.sh" "$here/diskspeed.py"; do debugfs -w -R "write $f /root/${f##*/}" "$dir/disk" >/dev/null 2>&1; done
debugfs -w -R "sif /root/go.sh mode 0100755" "$dir/disk" >/dev/null 2>&1
: >"$dir/raw"
echo "diskspeed: $(uname -r), $(nproc) CPUs, $(stat -f -c %T "$dir"), barrier=${BARRIER:-0}"
for r in $(seq "$rounds"); do
	for k in "$@"; do
		cp "$k" "$dir/linux" && chmod 755 "$dir/linux"
		env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR=/dev/shm timeout -k 5 180 "$dir/linux" mem=2G "ncpus=${NCPUS:-4}" "ubd0=$dir/disk" root=/dev/ubda rw \
			"rootflags=noinit_itable,barrier=${BARRIER:-0}" init=/root/go.sh con0=null,fd:1 con=null uml_dir="$dir/run" umid=speed panic=-1 \
			</dev/null >"$dir/log" 2>&1 || true
		tr -d '\0\r' <"$dir/log" | sed -n "s|^SPEED |$k |p" >"$dir/one"
		[ -s "$dir/one" ] || { tail -n 5 "$dir/log" >&2; echo "diskspeed: $k gave no numbers in round $r" >&2; exit 1; }
		cat "$dir/one" >>"$dir/raw"
	done
done
python3 -I "$here/diskspeed.py" --medians "$dir/raw" "$@"
