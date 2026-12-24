#!/bin/bash
# SPDX-License-Identifier: 0BSD
# Take out of the root of ubuntu-vm what is of the build, and what each
# machine makes for itself (audit.sh checks the result).
#
#   vm/image/clean.sh TREE
set -euo pipefail
tree=$(realpath "${1:?TREE}")
[ "$tree" != / ] && [ "$(cat "$tree/etc/hostname")" = ubuntu-vm ] || { echo "clean.sh: $tree is not the root of a build" >&2; exit 64; }
cd "$tree"
shopt -s nullglob dotglob
drop() { local p; for p in "$@"; do rm -rf --one-file-system -- "${tree:?}/${p:?}"; done; }
drop etc/ssh/ssh_host_* etc/iscsi/initiatorname.iscsi etc/.resolv.conf.systemd-resolved.bak etc/.pwd.lock
drop etc/passwd- etc/shadow- etc/group- etc/gshadow- etc/subuid- etc/subgid-
drop etc/update-motd.d/10-help-text etc/update-motd.d/50-motd-news etc/update-motd.d/91-release-upgrade
# Each login waits for these programs, also "ssh HOST COMMAND": no updates by
# themselves and no Ubuntu Pro on this machine, so they have nothing to say.
# 55-podos-vm prints the line of 00-header.
drop etc/update-motd.d/00-header etc/update-motd.d/91-contract-ua-esm-status etc/update-motd.d/92-unattended-upgrades
drop var/lib/apt/lists/* var/lib/dpkg/*-old var/lib/systemd/random-seed var/lib/dbus/machine-id
drop var/cache/man/* var/cache/ldconfig/* var/cache/apparmor/* var/cache/debconf/*-old var/cache/debconf/tmp.ci
# A build host with AppArmor fills the cache, and one without it does not.
touch -d "@${SOURCE_DATE_EPOCH:?}" var/cache/apparmor
drop var/log/* var/tmp/* tmp/* run/* boot/* root/.bash_history
install -d -m 755 var/log/journal	# systemd-tmpfiles sets its group at boot
ln -sfn ../run/systemd/resolve/stub-resolv.conf etc/resolv.conf
