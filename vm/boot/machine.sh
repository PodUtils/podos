# SPDX-License-Identifier: 0BSD
# One VM as an ordinary process of this host, for the tests of vm/. Sourced,
# with $w (its directory), $kernel and $passt set. VM_WRAP: a program that
# starts the kernel (kernels/linux/boot/noperso.c). VM_ENV: more variables for it.
# VM_WORDS: more words for the kernel; the kernel uml needs seccomp=off (T-160).
# VM_PASST: more options for passt. VM_CGROUP: the cgroup of the host for the kernel.
# VM_LOGIN: the seconds that a login after a start can take (default 180).
# shellcheck shell=bash disable=SC2154,SC2034 # The tests set and read these.
cpus=${VM_CPUS:-$(($(nproc) > 4 ? 4 : $(nproc)))}
what=${what:-vm check}
as=() pids=()
log() { printf '=== [%s] %s: %s\n' "$(date -u +%H:%M:%S)" "$what" "$*"; }
die() { echo "$what: fail: $*" >&2; tail -n 30 "$w/console" 2>/dev/null | cut -c1-200 >&2; echo "$what: the disk and the logs stay in $w" >&2; exit 1; }
own() { [ "${#as[@]}" = 0 ] || chown -R 1000:1000 "$@"; }
g() { ssh -F none -q -i "$w/key" -p "$port" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o "ConnectTimeout=${VM_WAIT:-30}" "${VM_USER:-root}@127.0.0.1" "$@"; }
cleanup() { kill "${pids[@]}" 2>/dev/null || true; pkill -KILL -f "^$w/linux " 2>/dev/null || true; }

# machine NAME: an empty directory $w for a machine, its seed and its port.
# The kernel and passt run as a user who can do nothing else on this host.
machine() {
	rm -rf "${w:?}" && mkdir -p "$w/seed/rw" "$w/run"
	ssh-keygen -q -t ed25519 -N '' -C "$1" -f "$w/key"
	cp "$w/key.pub" "$w/seed/authorized_keys"
	echo "$1" >"$w/seed/hostname"
	mkdir "$w/seed/modules" && cp "$(dirname "$kernel")"/modules.builtin* "$w/seed/modules/" 2>/dev/null || rmdir "$w/seed/modules"
	date -u -d "+5 hours" +%FT%TZ >"$w/seed/expires"
	cp "$kernel" "$w/linux" && cp "$passt" "$w/passt" && chmod 755 "$w/linux" "$w/passt"
	# A kernel that does not know this word ignores it. The machine then has no
	# seed, and its root can mount each directory of the host.
	"$w/linux" --help 2>/dev/null | grep -aF 'hostfs.<name>=' >/dev/null || die "the kernel $kernel does not know hostfs.NAME= (patch 0084 of linux-7.4)"
	if [ "$(id -u)" = 0 ]; then
		as=(setpriv --reuid 1000 --regid 1000 --clear-groups --inh-caps=-all --bounding-set=-all --no-new-privs)
		own "$w/seed" "$w/run"
		"${as[@]}" test -x "$w/run" || die "uid 1000 cannot enter $w: give a WORKDIR that others can enter"
	fi
	for port in $(seq 2300 2400); do (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null || break; done
	trap cleanup EXIT
	trap 'echo "$what: line $LINENO ended with $?: $BASH_COMMAND" >&2' ERR
}

# start: one life of the machine from $w/disk; $vm is the kernel.
start() {
	rm -f "$w/run/net.sock" 
	# shellcheck disable=SC2086 # VM_PASST is a list of words.
	"${as[@]}" "$w/passt" -f -q -s "$w/run/net.sock" --seqpacket --no-namespaces --fence -a 192.168.127.2 -n 255.255.255.0 \
		-g 192.168.127.1 --no-map-gw --no-dhcp --dns-forward 192.168.127.1 -m 65520 -t "127.0.0.1/$port:22" ${VM_PASST:--4} >>"$w/passt.log" 2>&1 &
	net=$! pids+=("$!")
	for _ in $(seq 100); do [ -S "$w/run/net.sock" ] && break; sleep 0.05; done
	[ -S "$w/run/net.sock" ] || { cat "$w/passt.log" >&2; die "passt gave no socket"; }
	# shellcheck disable=SC2086 # VM_WORDS is a list of words.
	([ -z "${VM_CGROUP:-}" ] || echo "$BASHPID" >"$VM_CGROUP/cgroup.procs"
	cd "$w/run" && exec "${as[@]}" env -i PATH=/usr/bin:/bin HOME="$w/run" TMPDIR=/dev/shm ${VM_ENV:-} ${VM_WRAP:-} "$w/linux" "mem=${VM_MEM:-3G}" "ncpus=$cpus" seccomp=on \
		"ubd0=$w/disk" rw "uml_dir=$w/run" umid=vm con0=null,fd:1 con=null \
		"vec0:transport=bess,dst=$w/run/net.sock,mac=5a:94:ef:e4:0c:ee,mtu=65520" "hostfs.seed=$w/seed" ${VM_WORDS:-}) \
		>>"$w/console" 2>&1 </dev/null &
	vm=$! pids+=("$!")
	login
}

# login: wait until the machine lets us in.
login() {
	local t=$SECONDS
	until VM_WAIT=3 g true 2>/dev/null; do
		[ -d "/proc/$vm" ] || die "the kernel ended before the login worked"
		[ $((SECONDS - t)) -lt "${VM_LOGIN:-180}" ] || die "no login after ${VM_LOGIN:-180} s"
		sleep 0.3
	done
	log "login after $((SECONDS - t)) s"
}
