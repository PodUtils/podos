#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The tests of the machine seed (images/files/base/usr/lib/podos/seed): a
# table of kernel command lines and the actions that the parser reports,
# and the early steps on a scratch root.
#
#   images/boot/seed-test.sh
#
# Exit codes: 0 all tests passed, 1 a test failed.
set -u

here=$(cd "$(dirname "$0")" && pwd)
seed="$here/../files/base/usr/lib/podos/seed"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fail=0
bad() { echo "seed-test: $*" >&2; fail=1; }

# expect "CMDLINE" "SEED LINE" "HOSTNAME LINE"
expect() {
	got=$(sh "$seed" --parse "$1" | paste -sd'|' -)
	[ "$got" = "$2|$3" ] || bad "parse [$1]: got [$got], want [$2|$3]"
}

expect "ro console=tty0" "seed none" "hostname none"
expect "podos.seed=hostfs:/srv/seed" "seed hostfs /srv/seed" "hostname none"
expect "rw podos.seed=9p:seed0 podos.hostname=box1 quiet" "seed 9p seed0" "hostname box1"
expect "podos.seed=virtiofs:tag" "seed virtiofs tag" "hostname none"
expect "podos.seed=disk:SEED" "seed disk SEED" "hostname none"
expect "podos.hostname=a.b-c.d" "seed none" "hostname a.b-c.d"
expect "podos.seed=hostfs:/a podos.seed=9p:b" "seed 9p b" "hostname none"
expect "podos.seed=hostfs:relative" "seed bad" "hostname none"
expect "podos.seed=hostfs:" "seed bad" "hostname none"
expect "podos.seed=nfs:host" "seed bad" "hostname none"
expect "podos.seed=hostfs" "seed bad" "hostname none"
expect "podos.seed=9p:" "seed bad" "hostname none"
expect 'podos.seed=hostfs:/a;b' "seed bad" "hostname none"
expect "podos.hostname=" "seed none" "hostname bad"
expect "podos.hostname=-bad" "seed none" "hostname bad"
expect "podos.hostname=bad-" "seed none" "hostname bad"
expect "podos.hostname=a..b" "seed none" "hostname bad"
expect "podos.hostname=a_b" "seed none" "hostname bad"
expect "podos.hostname=a.-b" "seed none" "hostname bad"
a62=$(printf 'a%.0s' $(seq 62))
expect "podos.hostname=$a62.b" "seed none" "hostname $a62.b"
expect "podos.hostname=${a62}a" "seed none" "hostname ${a62}a"
expect "podos.hostname=${a62}aa" "seed none" "hostname bad"
expect "podos.hostname=${a62}a.b" "seed none" "hostname bad"
expect "xpodos.seed=hostfs:/a podos.hostnames=x" "seed none" "hostname none"
[ "$(sh "$seed" --parse 2>&1 >/dev/null; echo $?)" != 0 ] || bad "parse with no argument must fail"

# The early steps on a scratch root: SEED_ROOT, SEED_DIR, SEED_CMDLINE.
mkdir -p "$t/seed/network" "$t/root"
echo "seedhost" >"$t/seed/hostname"
echo "ssh-ed25519 AAAA agent@test" >"$t/seed/authorized_keys"
echo "ssh-ed25519 BBBB root@test" >"$t/seed/authorized_keys.root"
echo "nameserver 10.0.2.3" >"$t/seed/resolv.conf"
echo "[Match]" >"$t/seed/network/05-seed.network"
uid=$(id -u)
gid=$(id -g)
runseed() { # CMDLINE
	echo "$1" >"$t/cmdline"
	SEED_ROOT="$t/root" SEED_DIR="$t/seed" SEED_UID=$uid SEED_GID=$gid SEED_ROOT_UID=$uid SEED_ROOT_GID=$gid SEED_CMDLINE="$t/cmdline" sh "$seed" early
}
out=$(runseed "podos.seed=hostfs:/x") || bad "early exit code"
[ "$(cat "$t/root/etc/hostname")" = seedhost ] || bad "hostname of the seed file"
[ "$(cat "$t/root/etc/resolv.conf")" = "nameserver 10.0.2.3" ] || bad "resolv.conf"
[ -f "$t/root/run/systemd/network/05-seed.network" ] || bad "network file"
[ "$(cat "$t/root/home/agent/.ssh/authorized_keys")" = "ssh-ed25519 AAAA agent@test" ] || bad "agent keys"
[ "$(cat "$t/root/root/.ssh/authorized_keys")" = "ssh-ed25519 BBBB root@test" ] || bad "root keys"
[ "$(stat -c %a "$t/root/home/agent/.ssh/authorized_keys")" = 600 ] || bad "key mode"
[ "$(stat -c %a "$t/root/home/agent/.ssh")" = 700 ] || bad "key directory mode"
echo "$out" | grep -q 'early steps done' || bad "no final log line"

runseed "podos.seed=hostfs:/x podos.hostname=cmdhost" >/dev/null
[ "$(cat "$t/root/etc/hostname")" = cmdhost ] || bad "the command-line hostname must win"

rm -f "$t/seed/authorized_keys.root"
rm -rf "${t:?}/root"
mkdir "$t/root"
echo "bad_name" >"$t/seed/hostname"
out=$(runseed "podos.seed=hostfs:/x") || bad "a bad hostname must not fail"
[ ! -f "$t/root/etc/hostname" ] || bad "an invalid seed hostname must be ignored"
echo "$out" | grep -q 'invalid hostname in the seed file' || bad "no log line for the bad hostname"
[ ! -e "$t/root/root/.ssh" ] || bad "root keys with no authorized_keys.root"

out=$(runseed "podos.seed=bogus") || bad "a bad seed must exit 0"
echo "$out" | grep -q 'bad podos.seed' || bad "no log line for a bad seed"
out=$(runseed "ro") || bad "no seed must exit 0"
echo "$out" | grep -q 'no podos.seed key' || bad "no log line for no seed"

[ "$fail" = 0 ] && echo "seed-test: pass"
exit "$fail"
