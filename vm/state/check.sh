#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The state of a machine goes from one host to another (vm/STATE.md). Two
# directories of this host play the two hosts.
#
#   vm/state/check.sh KERNEL PASST IMAGE.ext4.zst VM-STATE WORKDIR [save | restore]
#
# Host A boots the machine with ubd.dirty=. A database, files and a container
# write without end (guest-load.py) while vm-state saves again and again. Then
# all its processes are killed and its disk is deleted. Host B restores the
# last save onto a fresh image and boots it: what was done before that save
# must be there and right. B changes the machine, powers it off and saves
# without a guest. That state restores to the same bytes.
# For two real hosts: "save" does the part of host A and leaves WORKDIR/state
# and WORKDIR/ack. Copy both into the WORKDIR of the second host. "restore"
# does the part of host B there.
# Variables: those of vm/boot/machine.sh, SAVES (default 10), STILL_MS (the
# longest pause that passes, default 1000).
# Exit codes: 0 pass, 1 fail, 64 usage.
# shellcheck disable=SC1091,SC2034,SC2154 # machine.sh gives and takes variables.
set -euo pipefail
usage() { echo "usage: $0 KERNEL PASST IMAGE.ext4.zst VM-STATE WORKDIR [save | restore]" >&2; exit 64; }
[ $# -eq 5 ] || [ $# -eq 6 ] || usage
part=${6:-both}
case $part in both | save | restore) ;; *) usage ;; esac
kernel=$(realpath "$1") passt=$(realpath "$2") image=$(realpath "$3") tool=$(realpath "$4")
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$5" && top="$(realpath "$5")"
what="vm state check" w="$top/host-a"
. "$here/../boot/machine.sh"
PATH="$PATH:/usr/sbin:/sbin"
st="$top/state" VM_WORDS=${VM_WORDS:-}
rm -rf "$top/host-b"
fresh() { rm -f "$1" && zstd -dcq --long=27 "$image" | dd of="$1" bs=1M conv=sparse iflag=fullblock status=none; own "$1"; }
state() { "${as[@]}" "$w/vm-state" "$@"; }
host() { machine "$1" && cp "$tool" "$w/vm-state" && chmod 755 "$w/vm-state" && own "$st" && fresh "$w/disk"; }

if [ "$part" != restore ]; then
rm -rf "${st:?}" && mkdir -p "$st"
host machine-one
r=$(state init "$w/disk" "$st" "$(basename "$image" .ext4.zst)") || die init
log "host A: $r"
truncate -s 12G "$w/disk" && e2fsck -fp "$w/disk" >/dev/null && resize2fs "$w/disk" >/dev/null 2>&1
VM_WORDS="$VM_WORDS ubd.dirty=$w/run/dirty"
start
g 'mkdir -p /var/lib/load && cat >/var/lib/load/load.py' <"$here/guest-load.py"
g 'set -e; d=$(mktemp -d); mkdir $d/bin; cp /usr/bin/busybox $d/bin/; ln -s busybox $d/bin/sh; tar -C $d -c . | docker import - local/busybox >/dev/null
	docker run -d --name keep --restart always -v keep:/data local/busybox /bin/sh -c "while :; do echo x >>/data/log; /bin/busybox sleep 0.1; done" >/dev/null
	systemd-run -q --unit load python3 /var/lib/load/load.py run
	for i in $(seq 240); do [ ! -s /run/ack ] || exit 0; sleep 0.5; done; exit 1' || die "the load does not start"
sleep 3
ack=0
for n in $(seq "${SAVES:-10}"); do
	ack=$(g cat /run/ack)
	r=$(state save "$w/disk" "$st" --map "$w/run/dirty" --program "$w/linux") || die "save $n"
	log "save $n: ${r#vm-state: }"
	still=$(sed -n 's/.*stood still for \([0-9]*\) ms.*/\1/p' <<<"$r")
	[ "${still:-9999}" -le "${STILL_MS:-1000}" ] || die "the machine stood still for $still ms"
	case "$n:$r" in 1:*"read all"* | [2-9]*:*"by the map"* | 1?*:*"by the map"*) ;; *) die "save $n did not use the map as it should" ;; esac
	[ -z "$(pgrep -f "^$w/linux " | xargs -r -I{} sh -c 'grep -l "^State:.*T (stopped)" /proc/{}/status 2>/dev/null')" ] || die "a process still stands"
	echo "${r#vm-state: saved }" >"$w/seed/rw/saved"
	sleep 1
done
# The disk grows while a save runs (patch 0086 of the UML series, T-145).
rm -f "$top/grown"
(until [ -e "$top/grown" ]; do state save "$w/disk" "$st" --map "$w/run/dirty" --program "$w/linux" || exit 1; done) >"$top/grow.txt" 2>&1 &
saves=$!
truncate -s 13G "$w/disk"
g 'echo 1 >/sys/block/ubda/rescan && resize2fs /dev/ubda 2>&1 | tail -n 1' || die "the disk did not grow"
touch "$top/grown"
wait "$saves" || die "a save while the disk grew: $(tail -n 1 "$top/grow.txt")"
# The growth can end in the last moments of a save. Then this one is the first with the new size.
state save "$w/disk" "$st" --map "$w/run/dirty" --program "$w/linux" >>"$top/grow.txt" || die "the save after the growth"
grep -qx "size $((13 << 30))" < <(state show "$st") || die "the state has not the new size of the disk"
grep -q 'read all' "$top/grow.txt" || die "no save read the whole disk after the growth"
log "the disk grew to 13 GiB during $(wc -l <"$top/grow.txt") saves, $(grep -c 'read all' "$top/grow.txt") of them read all"
# A limit that is too short saves nothing and loses nothing: the state on host B
# is that of the save after it. A save with nothing left to read passes with
# each limit, so try until one is refused.
for n in $(seq 40); do
	rc=0; state save "$w/disk" "$st" --map "$w/run/dirty" --program "$w/linux" --still 0 || rc=$?
	[ "$rc" = 0 ] || break
done
[ "$rc" = 3 ] || die "save --still 0: exit $rc, not 3"
ack=$(g cat /run/ack)
r=$(state save "$w/disk" "$st" --map "$w/run/dirty" --program "$w/linux" --still "${STILL_MS:-1000}") || die "the save after one with --still 0"
log "after a save that --still 0 refused: ${r#vm-state: }"
case "$r" in *"by the map"*) ;; *) die "the save after one with --still 0 did not use the map" ;; esac
echo "${r#vm-state: saved }" >"$w/seed/rw/saved"
g 'run-parts /etc/update-motd.d' | grep -F "Saved: ${r#vm-state: saved }" || die "the login does not name the last save"
g 'systemctl is-active -q load && [ -n "$(docker ps -q --filter name=keep)" ]' || die "the load ended"
[ "$(g cat /run/ack)" -gt "$ack" ] || die "the database stands still"
log "host A: all processes are killed, the disk is deleted"
cleanup; wait 2>/dev/null || true
grep -aE 'BUG:|Oops|WARNING: CPU|rcu: INFO' "$w/console" | sed -n 1,5p | grep . && die "a fault in the kernel log"
rm -rf "${w:?}"
echo "$ack" >"$top/ack"
fi
[ "$part" != save ] || { log "pass: the state of host A is in $st"; exit 0; }

[ -d "$st" ] && ack=$(cat "$top/ack") || die "no state of host A in $top"
w="$top/host-b" pids=()
host machine-one
r=$(state restore "$st" "$w/disk") || die restore
log "host B: $r"
VM_WORDS="${VM_WORDS% ubd.dirty=*} ubd.dirty=$w/run/dirty"
start
r=$(g python3 /var/lib/load/load.py look "$ack" 2>&1) || die "the state is not right: $(tail -n 3 <<<"$r")"
log "host B: $r"
[ "$(stat -c %s "$w/disk")" = "$(state show "$st" | sed -n 's/^size //p')" ] || die "the disk of host B has another size than the state"
g 'dpkg --audit && for i in $(seq 50); do [ -n "$(docker ps -q --filter name=keep)" ] && break; sleep 0.5; done; a=$(docker exec keep /bin/busybox wc -l /data/log); sleep 1; [ "$(docker exec keep /bin/busybox wc -l /data/log)" != "$a" ]' || die "the container does not go on"
g 'echo second >/root/second; sync'
r=$(state save "$w/disk" "$st" --map "$w/run/dirty" --program "$w/linux") || die "a save on host B"
log "host B: $r"
g systemctl poweroff 2>/dev/null || true
for _ in $(seq 600); do [ -d "/proc/$vm" ] || break; sleep 0.2; done
[ ! -d "/proc/$vm" ] || die "no power-off"
if state save "$w/disk" "$st" --map "$w/run/dirty" --program "$w/linux" 2>/dev/null; then die "a save with the map of a guest that is gone"; fi
r=$(state save "$w/disk" "$st") || die "a save after the power-off"
log "host B, powered off: $r"
e2fsck -fn "$w/disk" >"$w/e2fsck" 2>&1 || { tail -n 20 "$w/e2fsck" >&2; die "e2fsck after the power-off"; }
fresh "$w/again"
state restore "$st" "$w/again" >/dev/null
cmp "$w/disk" "$w/again" || die "the restored disk differs"
log "pass: the state of $(du -sh "$st" | cut -f1) restores to the same bytes"
rm -rf "${w:?}" "${st:?}"
