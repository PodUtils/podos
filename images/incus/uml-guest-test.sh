#!/bin/bash
# SPDX-License-Identifier: 0BSD
# This test changes networking only in the disposable guest made by uml-test.sh.
set -euo pipefail
say() { echo "PODOS-INCUS-UML $*"; }
die() { say "FAIL $*"; exit 1; }
grep -qw 'podos.incus_qualify=1' /proc/cmdline && test "$(cat /etc/podos-image)" = agent-box ||
	die "not a test guest"
[ -b /dev/ubdb ] && [ "$(nproc)" -ge 2 ] || die "need the bundle and two CPUs"
finish() { say "RESULT $1"; sync; systemctl --no-block poweroff; }
trap 'finish "$?"' EXIT
export LC_ALL=C
mark=/var/lib/podos/podos-incus-qualify-reboot
if [ -f "$mark" ]; then
	! mountpoint -q /var/lib/incus || die "ephemeral state survived reboot"
	systemctl start incus.service || :
	! systemctl is-active --quiet incus.service || die "Incus ran without state mount"
	[ "$(systemctl show -p ConditionResult --value incus.service)" = no ] || die "mount guard did not refuse the start"
	[ ! -e /var/lib/incus/database ] || die "Incus wrote state to the root"
	say "reboot without the state mount: daemon start refused, no database on root"
	exit 0
fi
mkdir -p /run/qualification/bundle /var/lib/incus
mount -t erofs -o ro /dev/ubdb /run/qualification/bundle
b=/run/qualification/bundle/podos-incus; tool="$b/incus-offline"
cd /run/qualification
if "$tool" install-external "$b"; then die "accepted the base root"; else [ "$?" = 17 ]; fi
! grep -q '^ii' < <(dpkg-query -W -f '${db:Status-Abbrev}' incus-base 2>/dev/null) || die "changed base packages"
mount -t tmpfs -o size=800M,mode=0711 tmpfs /var/lib/incus
"$tool" install-external "$b"
"$tool" canary "$b"
[ "$(findmnt -n -o FSTYPE -T /var/lib/incus/storage-pools/default)" = tmpfs ] || die "pool uses the root"
say "external state, signed offline install, unprivileged no-NIC canary pass"

# Build another unprivileged container from the same verified BusyBox. The
# address lease and TLS request must run inside it, not in the parent.
f=$(awk '$1 == "fixture" && $2 == "busybox-static" {print $7}' "$b/MANIFEST")
dpkg-deb -x "$b/$f" busybox
r=img/rootfs; mkdir -p "$r"/{bin,sbin,etc,dev,proc,sys,tmp,run,root}
cp busybox/usr/bin/busybox "$r/bin/busybox"
ln -s busybox "$r/bin/sh"
printf '#!/bin/sh\nexec /bin/busybox sleep 600\n' >"$r/sbin/init"
chmod 755 "$r/sbin/init"
# Copy only the base guest's TLS client, its dynamic loader and its libraries.
curl=$(command -v curl); cp --parents "$curl" "$r"
while read -r f; do cp -L --parents "$f" "$r"; done < <(ldd "$curl" | awk '/=> \//{print $3} /^[[:space:]]*\//{print $1}' | sort -u)
cat >"$r/bin/lease" <<'SCRIPT'
#!/bin/sh
case "$1" in bound|renew)
 /bin/busybox ip addr add "$ip/24" dev "$interface" || exit 1
 /bin/busybox ip route replace default via "${router%% *}" || exit 1
 echo "nameserver ${dns%% *}" >/etc/resolv.conf
 ;; esac
SCRIPT
chmod 755 "$r/bin/lease"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=peer.test \
	-addext 'subjectAltName=DNS:peer.test' -keyout server.key -out "$r/etc/peer.crt" >/dev/null 2>&1
printf 'architecture: x86_64\ncreation_date: 1\n' >img/metadata.yaml
tar --numeric-owner --owner=0 --group=0 -C img -czf fixture.tar.gz metadata.yaml rootfs
incus image import fixture.tar.gz --alias q42
incus network create incusbr0 ipv4.address=10.66.0.1/24 ipv4.nat=false ipv6.address=none
incus init q42 q42 -c security.privileged=false -c limits.cpu=0-0 -c limits.cpu.allowance=20ms/100ms
incus network attach incusbr0 q42 eth0
incus start q42
x() { timeout 30 incus exec q42 -- "$@"; }
bb() { x /bin/busybox "$@"; }
read -r inner outer count < <(bb cat /proc/self/uid_map)
[ "$inner" = 0 ] && [ "$outer" -gt 0 ] && [ "$count" -ge 65536 ] || die "not an unprivileged container"
bb ip link set eth0 up
bb udhcpc -f -q -n -t 5 -T 1 -i eth0 -s /bin/lease
bb ip -4 addr show eth0 | grep 'inet 10\.66\.0\.' || die "no lease"
bb ip route | grep -w '10.66.0.1' || die "no gateway"
bb ping -c 1 -W 4 10.66.0.1

# Incus owns the quota on the instance's cgroup. Read the cgroup of the
# instance from the parent: /sys/fs/cgroup inside the payload can instead
# refer to a delegated child of that cgroup.
pid=$(incus query /1.0/instances/q42/state | python3 -c 'import json,sys;print(json.load(sys.stdin)["pid"])')
cg=$(awk -F: '$1=="0"{print $3}' "/proc/$pid/cgroup")
cg="/sys/fs/cgroup$cg"
quota=''; while [ "$cg" != /sys/fs/cgroup ]; do
	if [ -f "$cg/cpu.max" ] && [ "$(cat "$cg/cpu.max")" = '20000 100000' ]; then quota=$cg; break; fi
	cg=${cg%/*}
done
[ -n "$quota" ] || die "no enforced 20ms/100ms CPU quota"
[ "$(cat "$quota/cpuset.cpus.effective")" = 0 ] || die "wrong effective CPU set"
thr() { awk '$1=="nr_throttled"{print $2}' "$quota/cpu.stat"; }
a=$(thr)
x /bin/sh -c '/bin/busybox timeout 3 /bin/sh -c "while :; do :; done"; test "$?" = 143 -o "$?" = 124' || die 'the bounded workload failed'
z=$(thr)
[ "$z" -gt "$a" ] || die "the bounded workload did not throttle"
incus config unset q42 limits.cpu.allowance
[ "$(cut -d' ' -f1 "$quota/cpu.max")" = max ] || die "removing the quota did not remove the kernel limit"
say "cpuset=0 cpu.max=20000/100000 nr_throttled=$a->$z; quota removed: max"

# Open a file that the test marked and wait for a real fanotify event.
python3 - <<'CHECK'
import ctypes as C
import os
import select
import struct

lib = C.CDLL(None, use_errno=True)
lib.fanotify_mark.argtypes = [C.c_int, C.c_uint, C.c_uint64, C.c_int, C.c_char_p]
path = b"fanotify-fixture"
open(path, "wb").close()
fd = lib.fanotify_init(1 | 2, os.O_RDONLY)  # FAN_CLOEXEC | FAN_NONBLOCK
if fd < 0 or lib.fanotify_mark(fd, 1, 0x20, -100, path) < 0:  # ADD, FAN_OPEN
    raise OSError(C.get_errno(), os.strerror(C.get_errno()))
with open(path, "rb"):
    if not select.select([fd], [], [], 2)[0]:
        raise RuntimeError("no fanotify event")
    length, version, _, meta, mask, filefd, pid = struct.unpack_from("=IBBHQii", os.read(fd, 4096))
    if version != 3 or not (mask & 0x20) or pid != os.getpid() or filefd < 0:
        raise RuntimeError("wrong fanotify event")
    os.close(filefd)
os.close(fd)
CHECK
say "fanotify: received the marked file-open event"

# A TLS endpoint on another link forces FORWARD, even with no external
# adapter. Nothing here uses the internet or a host namespace.
ip netns add peer
ip link add peer0 type veth peer name ethp
ip link set ethp netns peer
ip addr add 192.0.2.1/30 dev peer0; ip link set peer0 up
ip -n peer addr add 192.0.2.2/30 dev ethp; ip -n peer link set ethp up
ip -n peer link set lo up
ip -n peer route add default via 192.0.2.1
ip netns exec peer openssl s_server -quiet -www -accept 192.0.2.2:8443 -key server.key -cert "$r/etc/peer.crt" >server.log 2>&1 &
for _ in {1..30}; do grep -q ':8443' < <(ip netns exec peer ss -Hltn) && break; sleep .2; done
# Give dnsmasq a guest-local name; it uses no upstream resolver in this test.
incus network set incusbr0 raw.dnsmasq 'address=/peer.test/192.0.2.2'
rules() {
	local input output rules
	rules=$(iptables -w -S DOCKER-USER)
	input=$(grep -Fxc -- '-A DOCKER-USER -i incusbr0 -j ACCEPT' <<<"$rules" || :)
	output=$(grep -Ec -- '^-A DOCKER-USER -o incusbr0 -m conntrack --ctstate (ESTABLISHED,RELATED|RELATED,ESTABLISHED) -j ACCEPT$' <<<"$rules" || :)
	[ "$input/$output" = 1/1 ] || die "bridge rule count $input/$output"
	iptables -w -S FORWARD | grep -Fx -- '-P FORWARD DROP' || die "expected Docker DROP baseline"
}
fetch() { x "$curl" -4 --noproxy '*' --connect-timeout 3 --max-time 5 --fail --silent --show-error --cacert /etc/peer.crt https://peer.test:8443/ >/dev/null; }
rules
fetch
systemctl restart docker.service
rules
fetch
# A different bridge has the same return route but no DOCKER-USER accept.
ip netns add other
ip link add altbr type bridge vlan_filtering 1
[ "$(cat /sys/class/net/altbr/bridge/vlan_filtering)" = 1 ] || die "bridge VLAN filtering is off"
say "bridge VLAN filtering: active"
ip addr add 198.51.100.1/30 dev altbr; ip link set altbr up
ip link add altv type veth peer name etha; ip link set etha netns other
ip link set altv master altbr; ip link set altv up
ip -n other addr add 198.51.100.2/30 dev etha; ip -n other link set etha up
ip -n other route add default via 198.51.100.1
ip netns exec other ping -c 1 -W 2 198.51.100.1 >/dev/null || die "negative-control link is down"
# GET by address with matching TLS SNI. A name or CA error is not an acceptable negative.
if ip netns exec other "$curl" --noproxy '*' --connect-timeout 2 --max-time 3 --silent --show-error \
	--resolve peer.test:8443:192.0.2.2 --cacert "$r/etc/peer.crt" https://peer.test:8443/ -o /dev/null; then
	die "unrelated bridge reached TLS peer"
else [ "$?" = 28 ] || die "unrelated bridge failed for a reason other than timeout"; fi
fetch
say "DHCP, DNS and verified TLS over incusbr0 before and after Docker restart; rule count 1+1; unrelated bridge blocked"
incus delete --force q42
incus image delete q42
mkdir -p /var/lib/podos
touch "$mark"
sync
systemctl --no-block reboot
trap - EXIT
