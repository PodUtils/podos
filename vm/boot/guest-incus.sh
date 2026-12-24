# SPDX-License-Identifier: 0BSD
# Incus beside Docker, inside the VM (vm/boot/check.sh, VM_INCUS=1). When
# Docker has to switch forwarding on, it closes FORWARD, and a container of
# Incus has no network. Needs the internet: Incus from the Ubuntu archive. The
# container is made here from busybox.
# shellcheck shell=bash
set -u
ok() { echo "vm check: pass: $*"; }
bad() { echo "vm check: FAIL: $*"; exit 1; }
# This script comes from the input, which incus would read as its settings.
incus() { command incus "$@" </dev/null; }
case ",${VM_SKIP:-}," in *,incus,*) echo "vm check: SKIP: incus"; exit 0 ;; esac
export DEBIAN_FRONTEND=noninteractive
for _ in 1 2 3; do apt-get -qq update >/dev/null 2>&1 && apt-get install -y -qq --no-install-recommends incus dnsmasq-base >/tmp/apt 2>&1 && break; sleep 10; done
type -P incus >/dev/null || bad "incus: no package: $(tail -n 2 /tmp/apt | tr '\n' '|')"
incus admin init --auto >/tmp/init 2>&1 || bad "incus: init: $(tail -n 2 /tmp/init | tr '\n' '|')"
d=$(mktemp -d) && mkdir -p "$d/rootfs/bin" "$d/rootfs/sbin" "$d/rootfs/etc" "$d/rootfs/proc" "$d/rootfs/sys" "$d/rootfs/dev" "$d/rootfs/tmp"
cp /usr/bin/busybox "$d/rootfs/bin/" && for a in sh ip ping wget nc sleep udhcpc; do ln -s busybox "$d/rootfs/bin/$a"; done
printf '#!/bin/sh\nwhile :; do sleep 100; done\n' >"$d/rootfs/sbin/init" && chmod 755 "$d/rootfs/sbin/init"
printf 'architecture: x86_64\ncreation_date: 1\nproperties:\n  description: busybox\n' >"$d/metadata.yaml"
tar -C "$d" -czf /tmp/box.tar.gz metadata.yaml rootfs && incus image import /tmp/box.tar.gz --alias box >/dev/null || bad "incus: image"
incus launch box c1 >/tmp/launch 2>&1 || bad "incus: launch: $(tail -n 3 /tmp/launch | tr '\n' '|') $(incus info c1 --show-log 2>&1 | tail -n 3 | tr '\n' '|')"
ok "incus: a container beside Docker"
gw=$(incus network get incusbr0 ipv4.address)
incus exec c1 -- ip link set eth0 up
incus exec c1 -- ip addr add "${gw%.*}.200/24" dev eth0 && incus exec c1 -- ip route add default via "${gw%/*}" || bad "incus: address"
systemctl -q is-active docker || bad "docker is down"
a=$(getent ahostsv4 archive.ubuntu.com | awk 'NR == 1 { print $1 }')
incus exec c1 -- wget -q -T 20 -O /dev/null --header "Host: archive.ubuntu.com" "http://$a/ubuntu/dists/noble/Release" || bad "incus: no network beside Docker: $(iptables -S FORWARD | sed -n 1,3p | tr '\n' '|')"
ok "incus: the network of a container beside Docker"
incus delete -f c1 >/dev/null; rm -rf "$d" /tmp/box.tar.gz
