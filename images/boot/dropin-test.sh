#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The check of the Docker drop-in of agent-box (GitHub #42): the drop-in
# names only incusbr0, each rule is made fail-safe, and systemd-analyze
# accepts the unit with the drop-in. Needs no image and no root.
#
#   images/boot/dropin-test.sh
#
# Exit codes: 0 all tests passed, 1 a test failed.
set -u

here=$(cd "$(dirname "$0")" && pwd)
f="$here/../files/agent/etc/systemd/system/docker.service.d/podos-incus.conf"
fail=0
bad() { echo "dropin-test: $*" >&2; fail=1; }

[ -f "$f" ] || { echo "dropin-test: no drop-in: $f" >&2; exit 1; }
n=$(grep -c '^ExecStartPost=-/bin/sh -c ' "$f")
[ "$n" = 2 ] || bad "want 2 fail-safe ExecStartPost lines, got $n"
[ "$(grep -c '^ExecStartPost=' "$f")" = "$n" ] || bad "an ExecStartPost line has no \"-\" prefix"
# Each rule names incusbr0 and goes to DOCKER-USER: no other interface.
grep '^ExecStartPost=' "$f" | grep -v -e 'DOCKER-USER -i incusbr0 -j ACCEPT' \
	-e 'DOCKER-USER -o incusbr0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT' | grep -q . &&
	bad "a rule does not match the two rules of GitHub #42"
grep -E '^ExecStartPost=' "$f" | grep -E -- '-[io] ' | grep -E -o -- '-[io] [^ ]+' | sort -u |
	grep -v -x -e '-i incusbr0' -e '-o incusbr0' | grep -q . && bad "a rule names another interface"

if command -v systemd-analyze >/dev/null; then
	t=$(mktemp -d)
	trap 'rm -rf "$t"' EXIT
	mkdir -p "$t/docker.service.d"
	printf '[Service]\nExecStart=/bin/true\n' >"$t/docker.service"
	cp "$f" "$t/docker.service.d/podos-incus.conf"
	# verify loads the drop-in of the unit path and warns on a bad key.
	out=$(systemd-analyze verify --man=no "$t/docker.service" 2>&1) || bad "systemd-analyze verify failed: $out"
	[ -z "$out" ] || bad "systemd-analyze verify warns: $out"
else
	echo "dropin-test: systemd-analyze is missing, parse check skipped" >&2
fi
[ "$fail" = 0 ] && echo "dropin-test: pass"
exit "$fail"
