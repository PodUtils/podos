# SPDX-License-Identifier: 0BSD
# The checks inside the VM (vm/boot/check.sh sends this file to bash there).
# shellcheck shell=bash
set -u
fail=0
ok() { echo "vm check: pass: $*"; }
bad() { echo "vm check: FAIL: $*"; fail=1; }
# VM_SKIP: checks that the kernel of the test is known to fail.
t() { local n=$1; shift; case ",${VM_SKIP:-}," in *",$n,"*) echo "vm check: SKIP: $n"; return ;; esac; if out=$("$@" 2>&1); then ok "$n"; else bad "$n: $(tail -n 3 <<<"$out" | tr '\n' '|' | cut -c1-300)"; fi; }

timeout 120 systemctl is-system-running --wait >/dev/null
s=$(systemctl is-system-running)
[ "$s" = running ] && ok "systemd: running" || bad "systemd: $s: $(systemctl --failed --plain --no-legend | tr '\n' ' ')"
[ "$(hostname)" = vm-check ] && getent hosts vm-check >/dev/null && ok "name from the seed" || bad "name: $(hostname)"
[ -s /run/../etc/machine-id ] && [ -s /etc/ssh/ssh_host_ed25519_key ] && ok "machine id and host keys of its own" || bad "machine id or host keys"
[ "$(id -u agent)" = 1000 ] && ok "agent is uid 1000" || bad agent
t "the notice at login" sh -c 'grep "h [0-9]*m left" /run/motd.dynamic && ! grep -E "pam_motd.so.*dynamic *\$" /etc/pam.d/sshd /etc/pam.d/login'
t "tailscaled outlives a full memory" grep -qx -- -900 "/proc/$(systemctl show -p MainPID --value tailscaled)/oom_score_adj"
t "sshd outlives a full memory, its sessions do not" sh -c 'grep -qx -- -1000 "/proc/$(systemctl show -p MainPID --value ssh)/oom_score_adj" && grep -qx 0 /proc/self/oom_score_adj'
t "the way in has a slice of its own, with 10 times the share" sh -c 'cd /sys/fs/cgroup && grep -qx 1000 login.slice/cpu.weight && grep -qx 1000 init.scope/cpu.weight && for u in ssh systemd-logind dbus tailscaled podos-vm-alive; do grep -q . "login.slice/$u.service/cgroup.procs" || { echo "$u"; exit 1; }; done'
# Tailscale SSH: a login shell that is a child of tailscaled (login or su -l).
t "the way in has a short slice, and its children" sh -c 'for p in 1 self $(systemctl show -p MainPID --value ssh systemd-logind dbus); do perl -e "\$b = \"\\0\" x 48; syscall 315, \$ARGV[0] eq \"self\" ? 0 : \$ARGV[0] + 0, \$b, 48, 0; exit((unpack \"LLQlLQQQ\", \$b)[5] != 1e6)" $p || { echo "$p"; exit 1; }; done; ! perl -e "\$b = \"\\0\" x 48; syscall 315, \$ARGV[0] + 0, \$b, 48, 0; exit((unpack \"LLQlLQQQ\", \$b)[5] != 1e6)" "$(systemctl show -p MainPID --value containerd)"'
t "a login by tailscaled does not outlive a full memory" sh -c 'for u in root agent; do test "$(systemd-run -q --wait --pipe -p OOMScoreAdjust=-900 su -l "$u" -c "cat /proc/self/oom_score_adj")" = 0 || exit 1; done'
t "a session is no first victim" sh -c 'systemctl start user@1000 && test "$(cat "/proc/$(systemctl show -p MainPID --value user@1000)/oom_score_adj")" = 0 && runuser -u agent -- env XDG_RUNTIME_DIR=/run/user/1000 systemctl --user show -p DefaultOOMScoreAdjust | grep -x "DefaultOOMScoreAdjust=0"'
# mount(8) starts /usr/sbin/mount.hostfs: with a kernel that has hostfs, the kernel mounts.
t "hostfs: the mount of the kernel" sh -c 'mkdir -p /mnt/seed && mount -t hostfs -o ro,/seed none /mnt/seed && findmnt -no FSTYPE,OPTIONS /mnt/seed | grep -E "^hostfs +ro" && test "$(cat /mnt/seed/hostname)" = "$(hostname)" && ! touch /mnt/seed/rw/no 2>/dev/null && test ! -e /run/hostfs && umount /mnt/seed'
# The disk, the kernel, passt and the SSH key of the host lie beside the seed.
t "hostfs: the seed, and nothing else of the host" sh -c 'mkdir -p /mnt/no && ! mount -t hostfs -o / none /mnt/no 2>/dev/null && ! mount -t hostfs -o /seed/.. none /mnt/no 2>/dev/null && ! mount -t hostfs -o /disk none /mnt/no 2>/dev/null && ! mountpoint -q /mnt/no'
t "no way to the memory of the kernel" sh -c 'rm -f /tmp/mem && mknod /tmp/mem c 1 1 && ! head -c 1 /tmp/mem >/dev/null 2>&1 && ! test -e /proc/kcore; r=$?; rm -f /tmp/mem; exit $r'
t "vm-seed keys: a key that the host adds now" sh -c "echo '# no key' | /usr/lib/podos/vm-seed keys && grep -qx '# no key' /home/agent/.ssh/authorized_keys && sed -i '/^# no key\$/d' /root/.ssh/authorized_keys /home/agent/.ssh/authorized_keys"
t "vm-seed keys: a file whose last line has no end" sh -c 'f=/root/.ssh/authorized_keys && cp $f /root/ak && printf "# last" >>$f && echo "# new" | /usr/lib/podos/vm-seed keys && grep -qx "# last" $f && grep -qx "# new" $f; r=$?; cat /root/ak >$f; rm /root/ak; sed -i "/^# new\$/d" /home/agent/.ssh/authorized_keys; exit $r'
if [ -e "/lib/modules/$(uname -r)/modules.builtin" ]; then t "modprobe of a built-in driver" modprobe overlay; else echo "vm check: SKIP: modprobe: no modules/ in the seed"; fi
t "podos-vm-tailnet starts" systemctl start podos-vm-tailnet
t "/ has all of its disk" sh -c 'd=$(blockdev --getsize64 "$(findmnt -nro SOURCE /)") && b=$(dumpe2fs -h "$(findmnt -nro SOURCE /)" 2>/dev/null | sed -n "s/^Block count: *//p") && test "$((b * 4096))" = "$d" && test "$d" -gt 9000000000'
t "the CA of the seed" sh -c 'ls /usr/local/share/ca-certificates/podos-vm-seed-*.crt | wc -l | grep -x 1 && openssl verify -CAfile /etc/ssl/certs/ca-certificates.crt /usr/local/share/ca-certificates/podos-vm-seed-*.crt'
t "IPv6 of the seed" sh -c 'ip -6 addr show dev eth0 | grep "inet6 2001:db8:127::2/64 scope global" && ip -6 route show default | grep "via fe80::1 dev eth0"'
t "sysctl: the image, then the command line" sh -c 'test "$(sysctl -n vm.dirty_bytes vm.dirty_background_bytes | paste -sd,)" = 209715200,41943040'
# A setting that comes after eth0 is up changes nothing.
t "eth0 has the queue fq, which drops nothing by age, with room for a burst" sh -c 'tc qdisc show dev eth0 | tee /dev/stderr | grep "^qdisc fq " | grep -w "limit 20000p flow_limit 10000p"'
t "capability of ping" sh -c 'getcap /usr/bin/ping | grep cap_net_raw'
# noinit_itable is in the superblock: no word of the command line sets it.
t "root mounted with discard and noinit_itable" sh -c 'findmnt -no OPTIONS / | grep discard && grep -qx noinit_itable "/proc/fs/ext4/$(basename "$(findmnt -nro SOURCE /)")/options" && ! pgrep ext4lazyinit'
t "DNS of the host" getent ahosts localhost
t "no way to a server of the host" sh -c "! timeout 5 bash -c 'echo GET >/dev/tcp/127.0.0.1/$HOST_PORT' && ! timeout 5 bash -c 'echo GET >/dev/tcp/192.168.127.1/$HOST_PORT'"
t "no way to the metadata address" sh -c "! timeout 5 bash -c 'exec 3<>/dev/tcp/169.254.169.254/80'"
if [ -z "${VM_OFFLINE:-}" ]; then
	t "HTTPS by name" curl -fsS -m 30 -o /dev/null https://archive.ubuntu.com/ubuntu/dists/noble/Release
	# The mirrors of Ubuntu can be in the middle of an update, with files that
	# do not match: that is no fault of the machine, so it is only a line.
	for _ in 1 2 3 4; do timeout 120 apt-get -qq update >/tmp/apt 2>&1 && break; sleep 10; done
	if [ -s /tmp/apt ]; then echo "vm check: note: apt-get update: $(tail -n 1 /tmp/apt | cut -c1-200)"; else ok "apt-get update"; fi
	rm -f /tmp/apt
fi
# Containers, with an image made here: no registry is asked.
d=$(mktemp -d) && mkdir "$d/bin" && cp /usr/bin/busybox "$d/bin/" && for a in sh ls cat nc; do ln -s busybox "$d/bin/$a"; done
t "docker: import" sh -c "tar -C $d -c . | docker import - local/busybox"
t "docker: run" sh -c 'docker run --rm local/busybox /bin/sh -c "echo in" | grep -x in'
# A GPU comes into a container as a CDI device (vm-gpu writes the file), with no
# other runtime: here a device that is only a variable.
t "docker: a CDI device of /run/cdi" sh -c 'mkdir -p /run/cdi && printf "{\"cdiVersion\":\"0.6.0\",\"kind\":\"podos.test/gpu\",\"devices\":[{\"name\":\"all\",\"containerEdits\":{\"env\":[\"PODOS_CDI=yes\"]}}]}" >/run/cdi/podos-test.json &&
	docker run --rm --device podos.test/gpu=all local/busybox /bin/sh -c "echo \$PODOS_CDI" | grep -x yes; r=$?; rm -f /run/cdi/podos-test.json; exit $r'
t "docker: forwarding is on, and FORWARD stays open" sh -c 'test "$(sysctl -n net.ipv4.ip_forward)" = 1 && iptables -S FORWARD | grep -x -- "-P FORWARD ACCEPT"'
t "docker: a build, and its steps have the score -10" sh -c 'cd "$(mktemp -d)" && printf "FROM local/busybox\nRUN [\"/bin/busybox\", \"grep\", \"-qx\", \"--\", \"-10\", \"/proc/self/oom_score_adj\"]\n" >Dockerfile && docker build -q .'
# The package has 3 starts in 60 s, and then Docker stays down.
t "docker: it starts again however often it ends" sh -c 'for i in 1 2 3 4 5; do p=$(systemctl show -p MainPID --value docker) && kill -KILL "$p" || exit 1
	for j in $(seq 100); do n=$(systemctl show -p MainPID --value docker); test "$n" != 0 -a "$n" != "$p" && systemctl -q is-active docker && break; sleep 0.3; done; done; docker run --rm local/busybox /bin/sh -c "echo in" | grep -x in'
# The rules of ip6tables: MASQUERADE for the network, and DNAT for a port that
# is published on an address of this machine (T-097).
t "docker: a network with IPv6" bash -c 'ip link add six0 type dummy && ip link set six0 up && ip addr add fd00:99::1/64 dev six0 nodad &&
	docker network create --ipv6 --subnet fd00:70d:1::/64 six && ip6tables -t nat -S POSTROUTING | grep -e "-s fd00:70d:1::/64 .*-j MASQUERADE" &&
	docker run -d --name six --network six -p "[fd00:99::1]:8066:80" local/busybox /bin/sh -c "while :; do echo six | nc -l -p 80; done" &&
	ip6tables -t nat -S DOCKER | grep -e "--dport 8066 .*-j DNAT" &&
	for i in $(seq 50); do test "$(timeout 2 cat </dev/tcp/fd00:99::1/8066)" = six && exit 0; sleep 0.2; done; exit 1'
docker rm -f six >/dev/null 2>&1; docker network rm six >/dev/null 2>&1; ip link del six0 2>/dev/null
t "podman: run" sh -c "tar -C $d -c . | podman import -q - local/busybox && podman run --rm localhost/local/busybox /bin/sh -c 'echo in' | grep -x in"
t "a compiler" sh -c 'cd /tmp && echo "int main(void){return 0;}" >a.c && gcc a.c -o a && ./a'
t "python venv" python3 -m venv /tmp/venv
t "node" node -e 'process.exit(1 + 1 === 2 ? 0 : 1)'
t "fstrim" fstrim /
rm -rf "$d" /tmp/a.c /tmp/a /tmp/venv
exit "$fail"
