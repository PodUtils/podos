#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The smoke test of the dind layer (image agent-box-dind), as root of
# images/boot/boxrun.sh with no network, or in a booted machine
# (images/boot/smoke-uml.sh): podos-docker starts Docker as root, then without
# root, then without root in a box whose /sys is partly covered. Each time an
# image is built, a container runs, and compose starts one. The image is one static program, so no registry is
# needed.
#
#   dindsmoke.sh              all of it
#   dindsmoke.sh container    only Docker without root, as this container is
#
# PODOS_SMOKE_LIMITED=1: a build host whose containers get no cgroup and no
# open_tree() can start Docker without root and build an image with it, and
# can run no container. The output then says what was not run.
# Exit codes: 0 done, 1 a step failed.
set -eu
fail() { echo "dindsmoke: $*" >&2; exit 1; }

docker compose version
docker buildx version
d=/tmp/dindsmoke
mkdir "$d"
printf '#include <stdio.h>\n#include <unistd.h>\nint main(void) { printf("box uid %%d\\n", getuid()); return 0; }\n' >"$d/hello.c"
gcc -static -o "$d/hello" "$d/hello.c"
printf 'FROM scratch\nCOPY hello /hello\nCMD ["/hello"]\n' >"$d/Dockerfile"
printf 'services:\n  hello:\n    image: podos-smoke\n' >"$d/compose.yaml"
chmod 755 "$d"
cat >"$d/use.sh" <<'U'
set -eu
cd /tmp/dindsmoke
docker build -q -t podos-smoke . >/dev/null
[ "${PODOS_SMOKE_LIMITED:-0}" = 0 ] || { echo "build: done as $(id -un); run and compose: NOT RUN (PODOS_SMOKE_LIMITED=1)"; exit 0; }
[ "$(docker run --rm podos-smoke)" = "box uid 0" ] || { echo "docker run gave another answer" >&2; exit 1; }
[ "$(docker run --rm --user 1000 podos-smoke)" = "box uid 1000" ] || { echo "docker run --user gave another answer" >&2; exit 1; }
docker compose -p smoke up --no-log-prefix 2>&1 | grep -q 'box uid 0' || { echo "docker compose up gave another answer" >&2; exit 1; }
docker compose -p smoke down >/dev/null 2>&1
echo "build, run and compose: done as $(id -un)"
U

limited=${PODOS_SMOKE_LIMITED:-0}
# gone FILE: wait until the daemon of this PID file has ended.
gone() {
	for _ in $(seq 60); do [ -e "$1" ] || return 0; sleep 0.5; done
	fail "dockerd does not end ($1)"
}
# rootless HOW: Docker without root, with no help from sudo. In a container
# and on a limited host sudo may have to move the range of ids.
rootless() {
	[ "$limited" = 1 ] || [ "$1" = "this container" ] || mv /etc/sudoers.d/agent /run/agent.sudo
	rc=0
	# shellcheck disable=SC2016
	su agent -c 'eval "$(podos-docker --env)" && [ -n "$DOCKER_HOST" ] &&
		docker info -f "{{.SecurityOptions}} runtime {{.DefaultRuntime}}" | grep rootless && sh /tmp/dindsmoke/use.sh' || rc=1
	[ ! -e /run/agent.sudo ] || mv /run/agent.sudo /etc/sudoers.d/agent
	[ "$rc" = 0 ] || fail "Docker without root does not work: $1"
	pkill -TERM -u agent -x rootlesskit || true
	for _ in $(seq 60); do pgrep -u agent -x 'rootlesskit|dockerd' >/dev/null || return 0; sleep 0.5; done
	fail "Docker without root does not end"
}
if [ "${1:-}" = container ]; then
	rootless "this container"
	echo "dindsmoke: pass (container)"
	exit 0
elif [ "$limited" = 1 ]; then
	echo "Docker as root: NOT RUN (PODOS_SMOKE_LIMITED=1)"
else
	/usr/local/bin/podos-docker 2>&1 | tee "$d/how" || true
	grep -Eq 'as root|systemd|it ran before' "$d/how" ||
		{ tail -n 20 /var/log/podos-docker.log >&2 || true; fail "no Docker as root"; }
	su agent -c "sh $d/use.sh" || fail "Docker as root does not work"
	if [ -d /run/systemd/system ]; then
		systemctl stop docker.socket docker.service
	else
		kill "$(cat /var/run/docker.pid)"
	fi
	gone /var/run/docker.pid
fi

rootless "a machine"
if [ "$limited" = 0 ]; then
	# An engine covers parts of /sys in a container: then runc cannot run.
	mount -t tmpfs -o ro tmpfs /sys/kernel
	rootless "a container with a covered /sys"
	umount /sys/kernel
	echo "dindsmoke: pass"
else
	echo "dindsmoke: pass, but LIMITED: no container ran"
fi
