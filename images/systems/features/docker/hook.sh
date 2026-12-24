#!/bin/bash
# SPDX-License-Identifier: 0BSD
set -eu
root=${1:?image root}
system=${SYSTEM:-debian}
if [ "$system" = alpine ]; then
	test -x "$root/etc/init.d/docker"
	test -x "$root/usr/bin/dockerd-rootless"
	install -m 755 "$(dirname "$0")/openrc-user" "$root/etc/init.d/docker-user"
	rm -f "$root/usr/lib/systemd/user/docker.service"
	chroot "$root" sh -eu -c '
		mkdir -p /etc/docker
		if [ ! -e /etc/docker/daemon.json ]; then
			echo "{\"shutdown-timeout\":45}" >/etc/docker/daemon.json
		fi
	'
else
	# The systemctl of the image: the container of the build has none.
	units() { chroot "$root" systemctl "$@"; }
	# The first client starts the system daemon. The user daemon starts on request.
	units disable docker.service containerd.service
	units enable docker.socket
	# Allow container shutdown to finish after a machine resumes under load.
	chroot "$root" python3 -I - <<'PYTHON'
import json
from pathlib import Path

path = Path("/etc/docker/daemon.json")
path.parent.mkdir(exist_ok=True)
config = json.loads(path.read_text()) if path.exists() else {}
if "shutdown-timeout" not in config:
    config["shutdown-timeout"] = 45
    path.write_text(json.dumps(config, indent=2) + "\n")
PYTHON
fi
chroot "$root" dockerd --validate --config-file /etc/docker/daemon.json
case $system in
arch) sh "$(dirname "$0")/arch-rootless.sh" "$root/usr/lib/podos/dockerd-rootless" ;;
alpine) ;;
*) test -x "$root/usr/share/docker.io/contrib/dockerd-rootless.sh"
   ln -sf /usr/share/docker.io/contrib/dockerd-rootless.sh "$root/usr/lib/podos/dockerd-rootless" ;;
esac
chroot "$root" sh -eu -c '
	user=$(getent passwd 1000 | cut -d: -f1)
	test -n "$user"
	HOME=/root docker context use default
	sudo -H -u "$user" -- docker context create rootless --docker host=unix:///run/user/1000/docker.sock
	sudo -H -u "$user" -- docker context use rootless
'
