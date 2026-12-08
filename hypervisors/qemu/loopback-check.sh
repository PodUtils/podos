#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The check of the option host-loopback of -netdev user (patch 0002).
#
#   hypervisors/qemu/loopback-check.sh DIST RELEASE ARCH
#
# qemu-system-x86_64 of DIST (with the data archive) boots the kernel
# native-x86_64 of a podos release (pinned by its SHA-256) under TCG with
# a static /init (loopback-init.c) three times: with host-loopback=off,
# with host-loopback=on, and with no option. loopback-peer.py listens on
# 127.0.0.1:P1 of the host and connects to the hostfwd rule
# tcp:127.0.0.1:P2-:8080. The guest connects to 10.0.2.2:P1, then
# accepts on 8080.
#   off:       the connect fails, the host accepts no connection, and the
#              hostfwd control passes.
#   on, none:  the connect passes, the host accepts it, and the hostfwd
#              control passes.
# The init is built with gcc -static in the Alpine image of pin.env
# (docker), or with LOOPBACK_CC (a C compiler that links static) if set.
# Only on amd64 hosts: the patch has no code for one architecture.
# Exit codes: 0 pass, 1 a check failed, 64 usage.
set -eu
[ "$#" -eq 3 ] || { echo "usage: loopback-check.sh DIST RELEASE ARCH" >&2; exit 64; }
dist=$1 release=$2 arch=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
. "$here/pin.env"
die() { echo "loopback: $*" >&2; exit 1; }
[ "$arch" = amd64 ] || { echo "loopback: no check on $arch hosts (amd64 only)"; exit 0; }

KERNEL_URL=https://github.com/PodUtils/podos/releases/download/podos-20261205-1ba8863/native-x86_64-bzImage
KERNEL_SHA256=65f204bf4fa53eb44a14ec0965b6cc51023d454041f8aba51c510241cc34e108
TIMEOUT=${LOOPBACK_TIMEOUT:-300}

work=$(mktemp -d)
peer=""
cleanup() {
	[ -z "$peer" ] || kill "$peer" 2>/dev/null || true
	rm -rf "$work"
}
trap cleanup EXIT INT TERM

for name in qemu-system-x86_64 qemu-data; do
	tar -xzf "$dist/$name-$release-linux-$arch.tar.gz" -C "$work"
done
qemu=$work/bin/qemu-system-x86_64
curl -qfsSL --retry 5 --max-time 600 -o "$work/bzImage" "$KERNEL_URL"
echo "$KERNEL_SHA256  $work/bzImage" | sha256sum -c - >/dev/null || die "$KERNEL_URL has another SHA-256"

mkdir "$work/root"
cp "$here/loopback-init.c" "$work/init.c"
if [ -n "${LOOPBACK_CC:-}" ]; then
	$LOOPBACK_CC -static -Os -o "$work/root/init" "$work/init.c"
else
	docker run --rm --platform linux/amd64 -v "$work:/w" "$IMAGE" /bin/sh -c \
		"apk add -q gcc musl-dev && gcc -static -Os -o /w/root/init /w/init.c && chown $(id -u):$(id -g) /w/root/init"
fi
sh "$root/scripts/check-static.sh" "$work/root/init" >/dev/null || die "the init is not static"
# The initramfs: one file /init in the newc format of cpio (no cpio tool).
python3 -I -c 'import sys
def e(n, m, d):
    n = n.encode() + b"\0"
    h = b"070701" + b"".join(b"%08X" % v for v in (1, m, 0, 0, 1, 0, len(d), 0, 0, 0, 0, len(n), 0))
    b = h + n
    b += b"\0" * (-len(b) % 4) + d
    return b + b"\0" * (-len(b) % 4)
d = open(sys.argv[1], "rb").read()
sys.stdout.buffer.write(e("init", 0o100755, d) + e("TRAILER!!!", 0, b""))' "$work/root/init" | gzip -9n >"$work/init.cpio.gz"

# boot MODE OPTION: one boot with the netdev option OPTION ("" for none).
boot() {
	mode=$1 opt=$2 log=$work/$1.log plog=$work/$1.peer
	rm -f "$work/ports"
	python3 -I "$here/loopback-peer.py" "$work/ports" "$TIMEOUT" >"$plog" 2>&1 &
	peer=$!
	i=0
	until [ -s "$work/ports" ]; do
		i=$((i + 1))
		[ "$i" -le 100 ] || die "$mode: the peer gives no ports"
		sleep 0.1
	done
	read -r p1 p2 <"$work/ports"
	rc=0
	timeout "$TIMEOUT" "$qemu" -accel tcg -M pc -cpu max -m 512M -smp 1 -nographic -no-reboot \
		-netdev "user,id=n0$opt,hostfwd=tcp:127.0.0.1:$p2-:8080" \
		-device virtio-net-pci,netdev=n0 \
		-kernel "$work/bzImage" -initrd "$work/init.cpio.gz" \
		-append "console=ttyS0 panic=-1 podos_port=$p1" </dev/null >"$log" 2>&1 || rc=$?
	sleep 1
	kill "$peer" 2>/dev/null || true
	wait "$peer" 2>/dev/null || true
	peer=""
	grep -a 'podos-loopback' "$log" | tr -d '\r' | sed "s/^/loopback: $mode: guest: /" || true
	sed "s/^/loopback: $mode: host: /" "$plog"
	if [ "$rc" != 0 ] || ! grep -aq PODOS-LOOPBACK-DONE "$log"; then
		tail -n 20 "$log" >&2
		die "$mode: fail: the guest did not end (qemu exit $rc)"
	fi
	accepts=$(grep -c '^peer: accept$' "$plog" || true)
	grep -q '^peer: forward ok$' "$plog" || die "$mode: fail: the hostfwd control did not pass"
	grep -aq 'podos-loopback: accept 8080 ok' "$log" || die "$mode: fail: the guest accepted no connection on 8080"
	case $mode in
	off)
		grep -aq "podos-loopback: connect 10.0.2.2:$p1 fail" "$log" || die "off: fail: the guest connected to 127.0.0.1:$p1 of the host"
		[ "$accepts" = 0 ] || die "off: fail: the host accepted $accepts connections"
		echo "loopback: off: pass: 10.0.2.2:$p1 does not reach 127.0.0.1:$p1 of the host; hostfwd works"
		;;
	*)
		grep -aq "podos-loopback: connect 10.0.2.2:$p1 ok" "$log" || die "$mode: fail: the guest did not connect to 127.0.0.1:$p1 of the host"
		[ "$accepts" -ge 1 ] || die "$mode: fail: the host accepted no connection"
		echo "loopback: $mode: pass: 10.0.2.2:$p1 reaches 127.0.0.1:$p1 of the host; hostfwd works"
		;;
	esac
}
boot off ",host-loopback=off"
boot on ",host-loopback=on"
boot none ""
"$qemu" -help | grep -q 'host-loopback=on|off' || die "the -netdev user help has no host-loopback"
echo "loopback: the help text of -netdev user has host-loopback"
echo "loopback: $release linux-$arch: pass"
