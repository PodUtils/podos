#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# How long does an SSH login take while the machine is busy (vm/README.md)?
#
#   vm/boot/latency.sh KERNEL PASST IMAGE.ext4.zst WORKDIR
#
# It boots the machine as vm/boot/check.sh does, and logs in once a second:
#   idle    nothing else runs
#   write   a service writes VM_WRITE_MB (default 4096) to the disk. Another one
#           calls sync(2) each 2 s and stores the time that it takes
#   cpu     VM_BUSY services (default 20), as so many containers, each with one
#           busy loop for each CPU, for VM_SECS (default 120: as many logins as in
#           the next phase, or the longest ones do not compare)
#   both    the two at once
# One line for each phase, in ms: logins, median, 90th percentile, longest.
# Variables: those of vm/boot/machine.sh; VM_MAX_MS (default 2000): a longer login
# in "idle" and "write" is a fault. The CPU load alone can take longer than that,
# so "both" has two limits: its median is at most that of "cpu" plus VM_BUSY_PCT
# percent (default 50), and no login takes longer than VM_BUSY_MAX_MS (default
# 12000). In 26 boots on GitHub runners the median was at most 28 percent above
# that of "cpu", and 620 of 621 logins took up to 9.7 s. With a kernel that lets
# the disk stop the logins (no patch 0122) the longest one took 6.5 to 19.4 s, in
# 7 of 8 boots more than 12 s; "write" and "sync" find such a kernel each time.
# The longest login of "cpu" is no measure: it varies from boot to boot. A login
# that fails is always a fault. VM_SYNC_MAX_MS
# (default 30000) for sync: a native kernel on a disk of 40 MB/s needs that long;
# VM_LABEL: a word for the lines; VM_DISK_MBS=N: the host writes at most N MB/s
# (a cgroup with io.max: needs root); VM_BEFORE: a command that the guest runs
# first, to compare settings.
# Exit codes: 0 pass, 1 fail, 64 usage.
# shellcheck disable=SC1091,SC2034,SC2154 # machine.sh gives and takes variables.
set -euo pipefail
[ $# -eq 4 ] || { echo "usage: $0 KERNEL PASST IMAGE.ext4.zst WORKDIR" >&2; exit 64; }
kernel=$(realpath "$1") passt=$(realpath "$2") image=$(realpath "$3")
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$4" && w="$(realpath "$4")/vm-latency"
export PATH="$PATH:/usr/sbin:/sbin"
what="vm latency${VM_LABEL:+ $VM_LABEL}"
. "$here/machine.sh"
machine vm-latency
max=${VM_MAX_MS:-2000} secs=${VM_SECS:-120} mb=${VM_WRITE_MB:-4096} busy=${VM_BUSY:-20} bad=0
zstd -dcq --long=27 "$image" | dd of="$w/disk" bs=1M conv=sparse iflag=fullblock status=none
own "$w/disk"
truncate -s "+$((mb * 2 + 1024))M" "$w/disk"
if [ -n "${VM_DISK_MBS:-}" ]; then
	slow=/sys/fs/cgroup/podos-vm-latency
	mkdir -p "$slow"
	dev=$(basename "$(realpath "$(findmnt -nvro SOURCE --target "$w")")")
	# io.max takes a whole disk, not a partition.
	[ ! -e "/sys/class/block/$dev/partition" ] || dev=$(basename "$(dirname "$(readlink -f "/sys/class/block/$dev")")")
	echo "$(cat "/sys/class/block/$dev/dev") wbps=$((VM_DISK_MBS * 1000000))" >"$slow/io.max"
	VM_CGROUP=$slow
fi
start
g 'systemctl is-system-running --wait' >/dev/null || true
[ -z "${VM_BEFORE:-}" ] || g "$VM_BEFORE" || die "VM_BEFORE"

ms() { echo $((${EPOCHREALTIME/./} / 1000)); }
# line NAME FILE: the numbers of a phase, from its times in FILE.
line() {
	[ -s "$2" ] || { echo "$what: $1: nothing measured"; return 1; }
	sort -n "$2" | awk -v n="$1" -v w="$what" '{ v[NR] = $1 } END { m = int((NR + 1) / 2); p = int(NR * 0.9 + 0.999)
		printf "%s: %-6s n=%-3d median %5d  p90 %5d  max %5d ms\n", w, n, NR, v[m], v[p], v[NR] }'
}
# logins NAME WHILE: log in once a second as long as WHILE is true.
logins() {
	local name=$1 a b n=0 f="$w/$1.ms"
	shift
	: >"$f"
	while "$@"; do
		a=$(ms)
		timeout 120 ssh -F none -v -E "$w/ssh.log" -i "$w/key" -p "$port" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=100 agent@127.0.0.1 true ||
			{ echo "$what: $name: a login failed after $(($(ms) - a)) ms"; bad=1; }
		b=$(($(ms) - a)) n=$((n + 1))
		echo "$b" >>"$f"
		[ "$b" -le "$max" ] || { why "$b" || true; }
		rm -f "$w/ssh.log"
		[ "$b" -le "$max" ] || { echo "$what: $name: a login took $b ms, more than $max"; bad=1; }
		[ "$b" -ge 1000 ] || sleep "$(printf '0.%03d' $((1000 - b)))"
	done
	line "$name" "$f" || bad=1
}
# why MS: where a login of MS stood: the last lines of ssh, of the machine for
# that time, and of passt.
why() {
	tail -n 4 "$w/ssh.log" | cut -c1-160
	g "journalctl --no-pager -o short-monotonic -u ssh -u systemd-logind -u dbus -u init.scope --since '$(($1 / 1000 + 5)) seconds ago' | tail -n 25 | cut -c1-200; dmesg | tail -n 5; cat /proc/pressure/*; ss -tn sport = :22; ps -eo pid,etimes,stat,wchan:24,args | grep -E 'sshd|logind|motd|run-parts' | grep -v grep"
	tail -n 3 "$w/passt.log"
	ss -tnp "sport = :$port or dport = :$port" | tail -n 8
}
for_secs() { [ "$SECONDS" -lt "$end" ]; }
writes() { [ ! -e "$w/seed/rw/wrote" ]; }
syncs() {
	g 'systemctl stop syncs; cat /run/syncs; rm -f /run/syncs /root/big*; sync' >"$w/syncs"
	line sync "$w/syncs" || bad=1
	[ "$(sort -n "$w/syncs" | tail -n 1)" -le "${VM_SYNC_MAX_MS:-30000}" ] || { echo "$what: a sync took too long"; bad=1; }
}
# The writer tells the host by hostfs that it is done: no login is needed.
write() {
	rm -f "$w/seed/rw/wrote"
	g "mkdir -p /run/tell && { mountpoint -q /run/tell || mount -t hostfs -o /seed/rw none /run/tell; }
		systemd-run -q --collect --expand-environment=no --unit syncs bash -c 'while :; do a=\${EPOCHREALTIME/./}; sync; echo \$(((\${EPOCHREALTIME/./} - a) / 1000)) >>/run/syncs; sleep 2; done'
		systemd-run -q --collect --expand-environment=no --unit writes bash -c 'a=\$SECONDS; dd if=/dev/zero of=/root/big bs=1M count=$mb; sync; echo \$((SECONDS - a)) >/run/tell/wrote'"
}
cpu() { g "for i in \$(seq $busy); do systemd-run -q --collect --expand-environment=no --unit busy-\$i bash -c 'for j in \$(seq $cpus); do while :; do :; done & done; wait'; done"; }

end=$((SECONDS + 15)) && logins idle for_secs
write && logins write writes && syncs
log "wrote $mb MB in $(cat "$w/seed/rw/wrote") s"
max=${VM_BUSY_MAX_MS:-12000}
cpu && end=$((SECONDS + secs)) && logins cpu for_secs
write && logins both writes && syncs
median() { sort -n "$1" | awk '{ v[NR] = $1 } END { print v[int((NR + 1) / 2)] }'; }
a=$(median "$w/cpu.ms") b=$(median "$w/both.ms")
[ "$b" -le $((a + a * ${VM_BUSY_PCT:-50} / 100)) ] || { echo "$what: both: the median is $b ms, with the CPU load alone $a ms"; bad=1; }
log "wrote $mb MB beside $busy busy services in $(cat "$w/seed/rw/wrote") s"
[ "$bad" = 0 ] || die "a login or a sync took too long"
log pass
cleanup; wait 2>/dev/null || true
rm -rf "${w:?}"
