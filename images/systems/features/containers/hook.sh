#!/bin/bash
# SPDX-License-Identifier: 0BSD
set -eu
root=${1:?image root}
# The systemctl of the image: the container of the build has none.
units() { chroot "$root" systemctl "$@"; }
# Each socket starts Podman on demand. The API exits after its idle timeout.
units enable podman.socket
units --global enable podman.socket
units disable podman-auto-update.timer podman-restart.service
units --global disable podman-auto-update.timer
# The proxy for macvlan with DHCP starts from its socket, not at each boot.
units disable netavark-dhcp-proxy.service
units enable netavark-dhcp-proxy.socket
# The command also runs when Docker Engine and Podman share a selection.
if [ ! -x "$root/usr/sbin/dockerd" ] && [ ! -x "$root/usr/bin/dockerd" ]; then
	chroot "$root" sh -eu -c '
		user=$(getent passwd 1000 | cut -d: -f1)
		test -n "$user"
		HOME=/root docker context create podman --docker host=unix:///run/podman/podman.sock
		HOME=/root docker context use podman
		runuser -u "$user" -- docker context create podman --docker host=unix:///run/user/1000/podman/podman.sock
		runuser -u "$user" -- docker context use podman
	'
fi
