#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The customize hook of mmdebstrap for ubuntu-vm (vm/image/build.sh), on the
# build host: the packages of other archives, the files, the settings, and
# the cleaning.
#
#   vm/image/hook.sh ROOT INPUTS
set -euo pipefail
root="${1:?ROOT}" in="${2:?INPUTS}"
[ "$(realpath "$root")" != / ] || { echo "hook.sh: ROOT is /" >&2; exit 64; }

# On a host that refuses mknod and mounts, /dev/null is an ordinary file. What
# a package writes there then comes back in each file that it makes from it.
[ -c "$root/dev/null" ] || { echo "hook.sh: /dev/null in the root is no device: let the build mount, or use PODOS_MMDEBSTRAP_MODE=unshare" >&2; exit 1; }

# The apt and dpkg options and the snapshot of the build stay outside.
rm -f "${root:?}/etc/apt/apt.conf.d/99mmdebstrap" "${root:?}/etc/dpkg/dpkg.cfg.d/99mmdebstrap" "${root:?}/etc/apt/sources.list"
mkdir -p "$root/tmp/podos"
cp -r "$in/debs" "$in/settings.sh" "$root/tmp/podos/"
DEBIAN_FRONTEND=noninteractive chroot "$root" sh -c 'dpkg -i --force-confdef --force-confold --force-unsafe-io /tmp/podos/debs/*.deb'
chroot "$root" apt-get -qq check
# The archives of these packages can add their own source lists.
find "$root/etc/apt/sources.list.d" -mindepth 1 -delete
tar -C "$root" --no-same-owner -xf "$in/files.tar"
chroot "$root" /tmp/podos/settings.sh
"$in/clean.sh" "$root"
