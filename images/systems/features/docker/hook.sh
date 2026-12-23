#!/bin/bash
# SPDX-License-Identifier: 0BSD
set -eu
root=${1:?image root}
# The systemctl of the image: the container of the build has none.
units() { chroot "$root" systemctl "$@"; }
# The first client starts the system daemon. The user daemon starts on request.
units disable docker.service containerd.service
units enable docker.socket
test -x "$root/usr/share/docker.io/contrib/dockerd-rootless.sh"
chroot "$root" sh -eu -c '
	user=$(getent passwd 1000 | cut -d: -f1)
	test -n "$user"
	HOME=/root docker context use default
	runuser -u "$user" -- docker context create rootless --docker host=unix:///run/user/1000/docker.sock
	runuser -u "$user" -- docker context use rootless
'
