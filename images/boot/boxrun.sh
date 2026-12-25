#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Run a command as root of an extracted image tree, as an engine runs a
# privileged container with no network: new UTS, network, mount, PID, IPC and
# cgroup namespaces, and the tree as the root of the mount namespace. A
# chroot is not enough: the kernel gives a program in a chroot no user
# namespace, which Chromium and Docker without root need.
#
#   images/boot/boxrun.sh TREE COMMAND [ARGUMENT...]
#
# /run, /tmp and /var/lib/docker are new tmpfs. Nothing stays mounted.
# Needs root. Exit codes: the exit code of the command, 1 a mount failed,
# 64 usage.
set -eu

[ $# -ge 2 ] && [ -d "$1/usr" ] || { echo "usage: $0 TREE COMMAND [ARGUMENT...]" >&2; exit 64; }
# shellcheck disable=SC2016
exec unshare --uts --net --mount --pid --ipc --cgroup --fork --kill-child /bin/sh -ec '
	t=$1
	shift
	mount --make-rprivate /
	mount --bind "$t" "$t"
	mount -t proc proc "$t/proc"
	# A build container can refuse a new sysfs: then the one of the host,
	# with its cgroup mount.
	mount -t sysfs sysfs "$t/sys" 2>/dev/null || mount --rbind /sys "$t/sys"
	mount -t cgroup2 cgroup2 "$t/sys/fs/cgroup" 2>/dev/null || [ -e "$t/sys/fs/cgroup/cgroup.procs" ]
	mount --rbind /dev "$t/dev"
	mount -t tmpfs -o mode=755 tmpfs "$t/run"
	mount -t tmpfs -o mode=1777 tmpfs "$t/tmp"
	mount -t tmpfs -o mode=710 tmpfs "$t/var/lib/docker"
	hostname podos
	cd "$t"
	mkdir run/old
	pivot_root . run/old
	cd /
	umount -l /run/old
	rmdir /run/old
	ip link set lo up
	exec "$@"
' - "$@"
