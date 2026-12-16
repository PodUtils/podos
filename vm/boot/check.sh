#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Boot the VM image on a UML kernel with passt as its network, as a person
# would use it, and check it through SSH (vm/README.md).
#
#   vm/boot/check.sh KERNEL PASST IMAGE.ext4.zst WORKDIR
#
# The kernel and passt run as ordinary processes: with root, as uid 1000
# and with no capability. The checks (vm/boot/guest.sh, in the guest):
# systemd has no failed unit, the name and the keys of the seed, the
# network by name and by number, the fence, Docker and Podman with an image
# made in the guest, the capabilities of files. Then a reboot (the state
# stays, the exit code says reboot), a file system check on the host, and a
# power-off.
# Variables: VM_MEM (default 3G), VM_CPUS (default: at most 4), VM_OFFLINE=1
# (no check that needs the internet), VM_WORDS (more words for the kernel),
# VM_SKIP (names of checks, with commas), VM_REBOOT_EXITS=1 (the kernel ends
# at a reboot with the code 10, as uml-inproc does: check that too).
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
[ $# -eq 4 ] || { echo "usage: $0 KERNEL PASST IMAGE.ext4.zst WORKDIR" >&2; exit 64; }
kernel=$(realpath "$1") passt=$(realpath "$2") image=$(realpath "$3")
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$4" && w="$(realpath "$4")/vm-check"
cpus=${VM_CPUS:-$(($(nproc) > 4 ? 4 : $(nproc)))}
log() { printf '=== [%s] vm check: %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die() { echo "vm check: fail: $*" >&2; tail -n 30 "$w/console" 2>/dev/null | cut -c1-200 >&2; exit 1; }

rm -rf "${w:?}" && mkdir -p "$w/seed/rw" "$w/run"
ssh-keygen -q -t ed25519 -N '' -C vm-check -f "$w/key"
cp "$w/key.pub" "$w/seed/authorized_keys"
echo vm-check >"$w/seed/hostname"
log "unpack $(basename "$image")"
zstd -dcq --long=27 "$image" | dd of="$w/disk" bs=1M conv=sparse iflag=fullblock status=none
cp "$kernel" "$w/linux" && cp "$passt" "$w/passt" && chmod 755 "$w/linux" "$w/passt"
# The kernel and passt as a user who can do nothing else on this host.
as=()
if [ "$(id -u)" = 0 ]; then
	chown -R 1000:1000 "$w/disk" "$w/seed" "$w/run"
	as=(setpriv --reuid 1000 --regid 1000 --clear-groups --inh-caps=-all --bounding-set=-all --no-new-privs)
	"${as[@]}" test -x "$w/run" || die "uid 1000 cannot enter $w: give a WORKDIR that others can enter"
fi
for port in $(seq 2300 2400); do (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null || break; done
# A server of the host that the guest must not reach.
python3 -I -m http.server --bind 127.0.0.1 --directory "$w/seed" $((port + 200)) >"$w/http.log" 2>&1 &
http=$!
pids=()
cleanup() { kill "$http" "${pids[@]}" 2>/dev/null || true; pkill -KILL -f "^$w/linux " 2>/dev/null || true; }
trap cleanup EXIT
g() { ssh -q -i "$w/key" -p "$port" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=3 "${VM_USER:-root}@127.0.0.1" "$@"; }

# start: one life of the machine; $vm is the kernel.
start() {
	rm -f "$w/run/net.sock" "$w/seed/rw/alive" "$w/seed/rw/end"
	"${as[@]}" "$w/passt" -f -q -s "$w/run/net.sock" --seqpacket --no-namespaces --fence -4 -a 192.168.127.2 -n 255.255.255.0 \
		-g 192.168.127.1 --no-map-gw --no-dhcp --dns-forward 192.168.127.1 -m 65520 -t "127.0.0.1/$port:22" >>"$w/passt.log" 2>&1 &
	net=$! pids+=("$!")
	for _ in $(seq 100); do [ -S "$w/run/net.sock" ] && break; sleep 0.05; done
	[ -S "$w/run/net.sock" ] || { cat "$w/passt.log" >&2; die "passt gave no socket"; }
	# shellcheck disable=SC2086 # VM_WORDS is a list of words.
	(cd "$w/run" && exec "${as[@]}" env -i PATH=/usr/bin:/bin HOME="$w/run" TMPDIR=/dev/shm "$w/linux" "mem=${VM_MEM:-3G}" "ncpus=$cpus" seccomp=on \
		"ubd0=$w/disk" root=/dev/ubda rw rootflags=noinit_itable "uml_dir=$w/run" umid=vm con0=null,fd:1 con=null \
		"vec0:transport=bess,dst=$w/run/net.sock,mac=5a:94:ef:e4:0c:ee,mtu=65520" "hostfs=$w" podos.hostseed=/seed ${VM_WORDS:-}) \
		>>"$w/console" 2>&1 </dev/null &
	vm=$! pids+=("$!")
	local t=$SECONDS
	until g true 2>/dev/null; do
		[ -d "/proc/$vm" ] || die "the kernel ended before the login worked"
		[ $((SECONDS - t)) -lt 180 ] || die "no login after 180 s"
		sleep 0.3
	done
	log "login after $((SECONDS - t)) s"
}

# stop WORD CODE: the guest ends with WORD; the kernel must exit with CODE.
stop() {
	local rc=0 t=$SECONDS
	g systemctl "$1" 2>/dev/null || true
	while [ -d "/proc/$vm" ]; do [ $((SECONDS - t)) -lt 120 ] || die "$1 did not end the kernel in 120 s"; sleep 0.2; done
	wait "$vm" || rc=$?
	case " $2 " in *" $rc "*) ;; *) die "$1: the kernel ended with $rc, not $2" ;; esac
	[ "$(cat "$w/seed/rw/end" 2>/dev/null)" = "$1" ] || die "$1: the guest wrote '$(cat "$w/seed/rw/end" 2>/dev/null)' to the seed"
	kill "$net" 2>/dev/null || true
	log "$1: exit $rc after $((SECONDS - t)) s"
}

log "kernel $(basename "$kernel"), mem=${VM_MEM:-3G}, $cpus CPUs"
start
g "VM_OFFLINE=${VM_OFFLINE:-} VM_SKIP='${VM_SKIP:-}' HOST_PORT=$((port + 200)) bash -s" <"$here/guest.sh" || die "a check in the guest"
VM_USER=agent g 'sudo -n true && docker ps >/dev/null && echo "vm check: pass: agent: sudo and docker"' || die "agent: sudo or docker"
g 'echo kept >/root/kept; sync'
if grep -q GET "$w/http.log"; then die "the guest reached a server of the host"; fi
# UML without the in-process mode starts again by itself: then 0 is the end.
if [ "${VM_REBOOT_EXITS:-}" = 1 ]; then
	stop reboot 10
	start
	g 'grep -qx kept /root/kept && [ "$(hostname)" = vm-check ]' || die "the state after a reboot"
	log "pass: reboot: the state stays"
fi
stop poweroff 0
PATH="$PATH:/usr/sbin:/sbin" e2fsck -fn "$w/disk" >"$w/e2fsck" 2>&1 || { tail -n 20 "$w/e2fsck" >&2; die "e2fsck after the power-off"; }
if grep -aE 'BUG:|Kernel panic|Oops|WARNING: CPU|segfault at' "$w/console" | head -n 5 | grep .; then die "a fault in the kernel log"; fi
log "pass"
rm -rf "${w:?}"
