#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Boot the VM image on a UML kernel with passt as its network, as a person
# would use it, and check it through SSH (vm/README.md).
#
#   vm/boot/check.sh KERNEL PASST IMAGE.ext4.zst WORKDIR
#
# The kernel and passt run as ordinary processes: with root, as uid 1000
# and with no capability. The lives of the machine:
#   1  a disk that the host made longer, a seed with each file (vm/SEED.md),
#      and the checks of vm/boot/guest.sh in the guest. The host makes the
#      disk longer while the machine writes. Then a reboot
#   2  the state stays, what the owner of the machine changed stays, a proxy
#      and a mirror in the seed. The machine fills its disk and powers off
#   3  the host makes the disk longer: there is room again. No proxy any more.
#      Then the host kills the kernel
#   4  rw/ of the seed is a wrong link, and the host repairs it. The machine says
#      that its last life ended without a shutdown
# Then a file system check on the host.
# Variables: VM_MEM (default 3G), VM_CPUS (default: at most 4), VM_OFFLINE=1
# (no check that needs the internet), VM_WORDS (more words for the kernel),
# VM_SKIP (names of checks, with commas), VM_REBOOT_EXITS=1 (the kernel ends
# at a reboot with the code 10, as uml-inproc does; without it, the kernel
# starts again in place, and with the word noreboot it ends), VM_INCUS=1
# (Incus beside Docker, vm/boot/guest-incus.sh: needs the internet),
# VM_IPV6="OPEN CLOSED" (two IPv6 addresses of this host, a global one and one
# of fc00::/7: life 3 has IPv6, reaches a server at the first one, and --fence
# keeps it from the second one).
# Exit codes: 0 pass, 1 fail, 64 usage.
# shellcheck disable=SC1091,SC2034,SC2154 # machine.sh gives and takes variables.
set -euo pipefail
[ $# -eq 4 ] || { echo "usage: $0 KERNEL PASST IMAGE.ext4.zst WORKDIR" >&2; exit 64; }
kernel=$(realpath "$1") passt=$(realpath "$2") image=$(realpath "$3")
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$4" && w="$(realpath "$4")/vm-check"
export PATH="$PATH:/usr/sbin:/sbin"
. "$here/machine.sh"
. "$here/../../kernels/linux/boot/klog.sh"
machine vm-check
words=${VM_WORDS:-}
log "unpack $(basename "$image")"
zstd -dcq --long=27 "$image" | dd of="$w/disk" bs=1M conv=sparse iflag=fullblock status=none
own "$w/disk"
# longer MIB: the host makes the disk longer, and does nothing else.
longer() { truncate -s "+$1M" "$w/disk"; }
longer 1024

# A server of the host that the guest must not reach.
python3 -I -m http.server --bind 127.0.0.1 --directory "$w/seed" $((port + 200)) >"$w/http.log" 2>&1 &
pids+=("$!")

# The rest of the seed: two keys that the machine takes one time, a CA, a file
# that is no CA, and IPv6.
mkdir "$w/seed/once" "$w/seed/ca"
for k in once gone; do ssh-keygen -q -t ed25519 -N '' -C "$k" -f "$w/key-$k"; done
cat "$w/key-once.pub" "$w/key-gone.pub" >"$w/seed/once/authorized_keys"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj "/CN=podos vm check CA" \
	-addext basicConstraints=critical,CA:TRUE -keyout "$w/ca.key" -out "$w/seed/ca/check.crt" 2>/dev/null
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj "/CN=no CA" \
	-addext basicConstraints=critical,CA:FALSE -keyout "$w/bad.key" -out "$w/seed/ca/bad.crt" 2>/dev/null
# A CA whose time begins in 2040. "openssl req" of 3.0 cannot make one.
mkdir "$w/later" && : >"$w/later/db" && echo 01 >"$w/later/serial"
printf '%s\n' '[ca]' 'default_ca=a' '[a]' "database=$w/later/db" "serial=$w/later/serial" "new_certs_dir=$w/later" 'default_md=sha256' \
	'policy=p' 'x509_extensions=e' '[p]' 'commonName=supplied' '[e]' 'basicConstraints=critical,CA:TRUE' >"$w/later/conf"
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=a later CA" -keyout "$w/later/key" -out "$w/later/csr" 2>/dev/null
openssl ca -batch -notext -selfsign -config "$w/later/conf" -startdate 20400101000000Z -enddate 20500101000000Z \
	-keyfile "$w/later/key" -in "$w/later/csr" -out "$w/seed/ca/later.crt" 2>"$w/later/log" || die "no certificate of 2040: $(tail -n 2 "$w/later/log")"
echo "2001:db8:127::2/64 fe80::1" >"$w/seed/ipv6"
echo 3 >"$w/seed/version"
own "$w/seed"

# has KEY: does this key open the machine?
has() { ssh -F none -q -i "$1" -p "$port" -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@127.0.0.1 true; }
pass() { log "pass: $*"; }
# fact NAME: a line of rw/state, what a launcher reads.
fact() { sed -n "s/^$1=//p" "$w/seed/rw/state" 2>/dev/null; }
# state LINE...: within 60 s rw/state has all of these lines, and is not older than 25 s.
state() {
	local l t=$SECONDS ok=""
	until [ -n "$ok" ]; do
		ok=1
		for l in "$@"; do grep -qxF -- "$l" "$w/seed/rw/state" 2>/dev/null || ok=""; done
		l=$(fact time) || l="" # empty while the host has taken the file away
		[ $(($(date +%s) - ${l:-0})) -le 25 ] || ok=""
		[ -n "$ok" ] || { [ $((SECONDS - t)) -lt 60 ] || die "rw/state has not: $*: $(paste -sd' ' "$w/seed/rw/state")"; sleep 0.3; }
	done
}

# stop WORD CODE: the guest ends with WORD; the kernel must exit with CODE.
stop() {
	local rc=0 t=$SECONDS
	g systemctl "$1" 2>/dev/null || true
	while [ -d "/proc/$vm" ]; do [ $((SECONDS - t)) -lt 120 ] || die "$1 did not end the kernel in 120 s"; sleep 0.2; done
	wait "$vm" || rc=$?
	case " $2 " in *" $rc "*) ;; *) die "$1: the kernel ended with $rc, not $2" ;; esac
	[ "$(fact state)" = "$1" ] || die "$1: the guest wrote state=$(fact state)"
	kill "$net" 2>/dev/null || true
	log "$1: exit $rc after $((SECONDS - t)) s"
}

# again: a kernel that starts again in place, with the same passt.
again() {
	local id t=$SECONDS
	id=$(g cat /proc/sys/kernel/random/boot_id)
	g systemctl reboot 2>/dev/null || true
	until [ "$(fact state)" = reboot ]; do [ $((SECONDS - t)) -lt 120 ] || die "reboot: no word in 120 s"; sleep 0.2; done
	login
	[ -d "/proc/$net" ] && [ "$(g cat /proc/sys/kernel/random/boot_id)" != "$id" ] || die "reboot in place"
	pass "reboot in place: the same kernel process and passt, and the network is there"
}

log "kernel $(basename "$kernel"), mem=${VM_MEM:-3G}, $cpus CPUs"
# A word of the command line wins over the sysctl file of the image.
VM_WORDS="$words sysctl.vm.dirty_background_bytes=41943040"
start
sed "s/^/[127.0.0.1]:$port /" "$w/seed/rw/ssh-host-keys" >"$w/known"
ssh -F none -q -i "$w/key" -p "$port" -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$w/known" root@127.0.0.1 true || die "rw/ssh-host-keys: SSH does not take them"
[ "$(fact seed)" = 3 ] && [ "$(fact boot)" = "$(g cat /proc/sys/kernel/random/boot_id)" ] || die "rw/state: $(cat "$w/seed/rw/state")"
state last=unknown
[ "$(wc -l <"$w/seed/rw/problems")" = 2 ] && grep -q '^ca/bad.crt: ' "$w/seed/rw/problems" && grep -q '^ca/later.crt: ' "$w/seed/rw/problems" || die "rw/problems: $(cat "$w/seed/rw/problems")"
has "$w/key-once" && has "$w/key-gone" || die "the keys of once/"
pass "the seed: host keys, state, problems, once"
g "VM_OFFLINE=${VM_OFFLINE:-} VM_SKIP='${VM_SKIP:-}' HOST_PORT=$((port + 200)) bash -s" <"$here/guest.sh" || die "a check in the guest"
VM_USER=agent g 'sudo -n true && docker ps >/dev/null && echo "vm check: pass: agent: sudo and docker"' || die "agent: sudo or docker"
VM_USER=agent g '[ "$NODE_EXTRA_CA_CERTS" = /etc/ssl/certs/ca-certificates.crt ] && [ -z "${https_proxy:-}" ]' || die "agent: the variables of the CA"
if [ -n "${VM_INCUS:-}" ]; then g "VM_SKIP='${VM_SKIP:-}' bash -s" <"$here/guest-incus.sh" || die "Incus beside Docker"; fi
# What a supervisor reads: ready, a unit that failed, a root that is read-only.
state state=running failed= root=rw
g 'systemd-run -q --unit bad false; sleep 1; systemctl is-failed bad' >/dev/null || die "a unit that fails"
state state=degraded failed=bad.service
g 'systemctl reset-failed bad'
state state=running failed=
if g 'test -r /proc/inproc_memory'; then state host_short=0; [ "$(fact host_free_mb)" -gt 0 ] || die "rw/state: host_free_mb"; fi
pass "rw/state: running, degraded with the name of the unit, running"
# The host changes the notice of the login.
echo "the host says hello" >"$w/seed/rw/notice" && own "$w/seed/rw/notice" && t=$SECONDS
until [ -n "$(g 'cat /run/motd.dynamic' | grep "the host says hello")" ]; do [ $((SECONDS - t)) -lt 30 ] || die "rw/notice does not come into the notice of the login"; sleep 0.5; done
rm "$w/seed/rw/notice"
pass "rw/notice: in the notice of the login after $((SECONDS - t)) s"
# An address on the tailnet that comes after the machine has looked for it.
[ ! -e "$w/seed/rw/tailnet-ip" ] || die "rw/tailnet-ip without a tailnet"
g 'ip addr add 100.64.0.9/32 dev tailscale0'
for _ in $(seq 60); do [ "$(cat "$w/seed/rw/tailnet-ip" 2>/dev/null)" != 100.64.0.9 ] || break; sleep 0.5; done
[ "$(cat "$w/seed/rw/tailnet-ip" 2>/dev/null)" = 100.64.0.9 ] || die "rw/tailnet-ip: a late address does not come"
g 'ip addr del 100.64.0.9/32 dev tailscale0'
pass "rw/tailnet-ip: also an address that comes late"
# More room at once: the host makes the disk longer while the machine writes.
room() { g 'df -B1M --output=size / | tail -n 1'; }
case ",${VM_SKIP:-}," in
*",more room at once,"*) log "SKIP: more room at once" ;;
*)
	had=$(room)
	g 'systemd-run -q --unit writes sh -c "while :; do dd if=/dev/urandom of=/root/writes bs=1M count=20 conv=fsync 2>/dev/null; done"'
	longer 1024
	t=$SECONDS
	while [ "$(room)" -lt $((had + 900)) ]; do [ $((SECONDS - t)) -lt 40 ] || die "/ has $(room) MiB, $had before the disk got 1024 more"; sleep 1; done
	t=$((SECONDS - t))
	longer 512
	# Two at once, as the machine does it by itself each 10 s.
	r=$(g '/usr/lib/podos/vm-seed grow 2>&1 & a=$!; /usr/lib/podos/vm-seed grow 2>&1 && wait "$a"') || die "vm-seed grow in a machine that runs: $r"
	[ "$(room)" -ge $((had + 1350)) ] || die "vm-seed grow: / has $(room) MiB, $had before the disk got 1536 more"
	g 'systemctl -q is-active writes && systemctl stop writes && rm /root/writes' || die "the writer ended while the disk grew"
	pass "more room at once: / went from $had to $(room) MiB while the machine wrote ($t s by itself, then vm-seed grow)"
	;;
esac
# A container that does not listen to SIGTERM, as a shell that is process 1 does:
# it must not hold up a power-off, and it is there again in the next life.
g 'docker run -d --name keep --restart always local/busybox /bin/sh -c "while :; do /bin/busybox sleep 1; done"' >/dev/null || die "a container that goes on"
# The owner of the machine takes a key out.
g 'echo kept >/root/kept; sed -i "/ gone\$/d" /root/.ssh/authorized_keys /home/agent/.ssh/authorized_keys; sync'
if grep -q GET "$w/http.log"; then die "the guest reached a server of the host"; fi

if [ "${VM_REBOOT_EXITS:-}" = 1 ]; then
	stop reboot 10
else
	again
	stop poweroff 0
fi

rm "$w/seed/hostname" && echo vm-second >"$w/seed/once/hostname"
printf '%s\n' https_proxy=http://proxy.invalid:3128 http_proxy=http://proxy.invalid:3128 no_proxy=localhost,127.0.0.1 'https_proxy=$(id)' >"$w/seed/proxy"
echo http://mirror.invalid/ubuntu >"$w/seed/mirror"
# The driver of a GPU, on a machine that has none: the files go in place before
# Docker starts, and rw/problems says what is missing.
mkdir -p "$w/seed/driver/lib" "$w/seed/driver/bin" "$w/seed/driver/icd"
echo 1.2.3 >"$w/seed/driver/version" && echo library >"$w/seed/driver/lib/libcuda.so.1.2.3" && ln -s libcuda.so.1.2.3 "$w/seed/driver/lib/libcuda.so.1"
printf '#!/bin/sh\necho driver tool\n' >"$w/seed/driver/bin/nvidia-smi"
own "$w/seed"
VM_WORDS="$words$([ "${VM_REBOOT_EXITS:-}" = 1 ] || echo " noreboot")"
start
g 'grep -qx kept /root/kept && [ "$(hostname)" = vm-second ]' || die "the state after a reboot"
state "last=$([ "${VM_REBOOT_EXITS:-}" = 1 ] && echo reboot || echo poweroff)"
pass "reboot: the state stays, and the machine says how its last life ended"
g 'for i in $(seq 60); do [ -z "$(docker ps -q --filter name=keep --filter status=running)" ] || exit 0; sleep 1; done; exit 1' || die "a container with --restart always is not there after a reboot"
pass "reboot: the container goes on"
has "$w/key-once" && ! has "$w/key-gone" || die "once/: a key that the owner has taken out is there again"
grep -q '^proxy: ' "$w/seed/rw/problems" || die "proxy: a wrong line is no problem"
g '[ "$https_proxy$HTTPS_PROXY" = http://proxy.invalid:3128http://proxy.invalid:3128 ] && [ "$no_proxy" = localhost,127.0.0.1 ] &&
	[ "$(docker info --format "{{.HTTPSProxy}}")" = http://proxy.invalid:3128 ] &&
	[ -n "$(apt-config dump Acquire::https::Proxy | grep proxy.invalid)" ] && ! grep -rq "(id)" /etc/environment /run/podos-vm' || die "the proxy of the seed"
g '[ "$(grep -c "^URIs: http://mirror.invalid/ubuntu\$" /etc/apt/sources.list.d/ubuntu.sources)" = 2 ]' || die "the mirror of the seed"
pass "the proxy and the mirror of the seed: logins, Docker, apt"
grep -q '^driver: the seed has driver/, and the machine has no /dev/nvidiactl' "$w/seed/rw/problems" || die "driver/: rw/problems: $(cat "$w/seed/rw/problems")"
g '[ "$(cat /usr/local/nvidia/lib/libcuda.so.1)" = library ] && [ "$(nvidia-smi)" = "driver tool" ] && [ ! -e /run/cdi/nvidia.yaml ] &&
	grep -qx /usr/local/nvidia/lib /etc/ld.so.conf.d/podos-vm-nvidia.conf && nvidia-ctk --version >/dev/null && [ "$(systemctl is-enabled nvidia-cdi-refresh.path)" = masked ] && systemctl is-active docker >/dev/null &&
	n=$(stat -c %i /usr/local/nvidia/version) && ! /usr/lib/podos/vm-gpu 2>/dev/null && [ "$(stat -c %i /usr/local/nvidia/version)" = "$n" ]' ||
	die "driver/: $(g 'ls -lR /usr/local/nvidia; journalctl -b -u podos-vm-gpu --no-pager | tail')"
pass "the driver of a GPU goes in place one time, and a machine with no GPU says so"
g 'hostname vm-owner && echo vm-owner >/etc/hostname; fallocate -l "$(df -B1 --output=avail / | tail -n 1)" /root/full; dd if=/dev/zero of=/root/rest bs=64k 2>/dev/null; sync
	[ "$(df -k --output=avail / | tail -n 1)" -lt 100 ]' || die "the disk is not full"
if [ "${VM_REBOOT_EXITS:-}" = 1 ]; then stop poweroff 0; else stop reboot 10; fi

longer 1024
rm -r "$w/seed/proxy" "$w/seed/driver"
VM_WORDS=$words
if [ -n "${VM_IPV6:-}" ]; then
	VM_PASST="-a 2001:db8:127::2 -g fe80::1"
	for a in $VM_IPV6; do python3 -I -m http.server --bind "$a" --directory "$w/run" $((port + 201)) >>"$w/http6.log" 2>&1 & pids+=("$!"); done
fi
start
if [ -n "${VM_IPV6:-}" ]; then
	g "curl -fsS -m 20 -o /dev/null 'http://[${VM_IPV6% *}]:$((port + 201))/' && ! curl -fsS -m 5 -o /dev/null 'http://[${VM_IPV6#* }]:$((port + 201))/' 2>/dev/null" ||
		die "IPv6: $(g 'ip -6 addr show dev eth0; ip -6 route') $(cat "$w/http6.log")"
	[ "$(grep -c GET "$w/http6.log")" = 1 ] || die "IPv6: the guest reached a server behind the fence"
	pass "IPv6: a global address answers, a private one is closed"
fi
g '[ "$(df -m --output=avail / | tail -n 1)" -gt 700 ] && dd if=/dev/zero of=/root/more bs=1M count=100 status=none && systemctl is-system-running --wait' || die "a full disk that grows: $(g 'df -m /; systemctl --failed')"
pass "a full disk that grows has room"
g '[ "$(hostname)" = vm-owner ] && [ -z "${https_proxy:-}" ] && ! grep -rqs proxy.invalid /etc/environment /etc/apt/apt.conf.d /run/podos-vm' || die "the name of the owner, or a proxy that is no longer in the seed"
pass "the name that the owner gave stays; the proxy is gone with its file"
# The host ends the machine with no word.
kill -KILL "$vm"
wait "$vm" 2>/dev/null || true
pkill -KILL -f "^$w/linux " || true
kill "$net" 2>/dev/null || true
# rw/ of the seed is a link that leaves the share: the console says it, and the
# machine works. When the host has repaired it, rw/state comes.
mv "$w/seed/rw" "$w/rw-away" && ln -s "$w/rw-away" "$w/seed/rw"
lines=$(wc -l <"$w/console")
start
g 'timeout 120 systemctl is-system-running --wait' || die "rw/ is a link: $(g 'systemctl --failed --plain --no-legend')"
t=$SECONDS
until [ "$(tail -n "+$lines" "$w/console" | grep -c -e 'vm-seed: the host gets no rw/state: .*Share the real one' -e 'vm-seed: state=running')" = 2 ]; do
	[ $((SECONDS - t)) -lt 60 ] || die "rw/ is a link: the console does not say it: $(tail -n "+$lines" "$w/console" | grep vm-seed)"
	sleep 0.5
done
rm "$w/rw-away/ssh-host-keys" "$w/seed/rw" && mv "$w/rw-away" "$w/seed/rw"
pass "rw/ is a link that leaves the share: the console has the reason and the state"
state last=lost root=rw
[ -s "$w/seed/rw/ssh-host-keys" ] || die "rw/ is there again, and has no host keys"
# The machine loses the right to write there, and gets it again.
lines=$(wc -l <"$w/console") t=$SECONDS
chmod 555 "$w/seed/rw"
until [ -n "$(tail -n "+$lines" "$w/console" | grep 'vm-seed: the host gets no rw/state: .*cannot write')" ]; do
	[ $((SECONDS - t)) -lt 40 ] || die "rw/ that the machine cannot write to: the console does not say it"
	sleep 0.5
done
chmod 755 "$w/seed/rw" && rm -f "$w/seed/rw/state"
state state=running root=rw
pass "rw/ that the machine cannot write to: the console says it, and the state comes again after the repair"
pass "after an end without a shutdown the machine says last=lost"
stop poweroff 0
e2fsck -fn "$w/disk" >"$w/e2fsck" 2>&1 || { tail -n 20 "$w/e2fsck" >&2; die "e2fsck after the power-off"; }
if kernel_faults "$w/console" || grep -aE 'Kernel panic|segfault at' "$w/console"; then die "a fault in the kernel log"; fi
log "pass"
rm -rf "${w:?}"
