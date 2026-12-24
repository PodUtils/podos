#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The check of the variant qemu-pcid after hypervisors/qemu/check.sh
# (ported from pkgs/qemu-pcid/check.sh of PodUtils/static-pkgs).
#
#   hypervisors/qemu/variants/check-pcid.sh DIST RELEASE ARCH
#
# The CPU model max under TCG has the feature pcid, and the control (the
# qemu-system-x86_64 of static-pkgs qemu-11.1.3.1, pinned by its SHA-256,
# with no patch) has not; qemu-system-x86_64 runs q35 with 4 CPUs until the
# time limit, with SeaBIOS, qboot and -cpu max. A guest with no OS
# (pcid-test.S, built with clang in the Alpine image of pin.env) checks that
# a saved TLB context keeps its own mappings and loses each global page that
# another context invalidates.
# Exit codes: 0 pass, 1 a check failed, 64 usage.
set -eu
[ "$#" -eq 3 ] || { echo "usage: check-pcid.sh DIST RELEASE ARCH" >&2; exit 64; }
dist=$1 release=$2 arch=$3
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../pin.env"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
die() { echo "check: $*" >&2; exit 1; }
# The control: the qemu-system-x86_64 of qemu-11.1.3.1, with no patch.
case $arch in
	amd64) STOCK_SHA256=041d603c42f1b0de859393f017f9a15d6482060e3c0223af8e37172103b9293e ;;
	arm64) STOCK_SHA256=d8df8b50c4c0d009c486f668cda94b42a39a577bc5b16d08efadaf6610e64d6c ;;
	*) die "no host $arch" ;;
esac
STOCK_URL=https://github.com/PodUtils/static-pkgs/releases/download/qemu-11.1.3.1/qemu-system-x86_64-11.1.3.1-linux-$arch.tar.gz
tar -xzf "$dist/qemu-system-x86_64-$release-linux-$arch.tar.gz" -C "$work"
tar -xzf "$dist/qemu-data-$release-linux-$arch.tar.gz" -C "$work"
qemu=$work/bin/qemu-system-x86_64
# The value of the feature pcid of the CPU model max under TCG: true,
# false, or none.
pcid() {
	printf '%s\n' '{"execute":"qmp_capabilities"}' \
		'{"execute":"query-cpu-model-expansion","arguments":{"type":"full","model":{"name":"max"}}}' \
		'{"execute":"quit"}' |
		timeout 60 "$1" -machine none -accel tcg -nodefaults -display none -qmp stdio 2> /dev/null |
		python3 -I -c '
import json, sys
for line in sys.stdin:
	try:
		m = json.loads(line)
	except ValueError:
		continue
	r = m.get("return")
	if isinstance(r, dict) and "model" in r:
		v = r["model"].get("props", {}).get("pcid")
		print("none" if v is None else str(v).lower())
		sys.exit(0)
print("none")'
}
got=$(pcid "$qemu")
[ "$got" = true ] || die "the CPU model max under TCG has pcid=$got, not true"
mkdir "$work/stock"
curl -qfsSL --retry 5 --max-time 300 -o "$work/stock.tar.gz" "$STOCK_URL"
echo "$STOCK_SHA256  $work/stock.tar.gz" | sha256sum -c - > /dev/null || die "$STOCK_URL has another SHA-256"
tar -xzf "$work/stock.tar.gz" -C "$work/stock"
stock=$(pcid "$work/stock/bin/qemu-system-x86_64")
[ "$stock" != true ] || die "the qemu-system-x86_64 of qemu-11.1.3.1 also has pcid: the check proves nothing"
echo "check: the CPU model max under TCG has pcid=true (qemu-11.1.3.1: pcid=$stock)"

# isa-debug-exit gives the result R of the guest as the exit code 2R+1.
cp "$here/pcid-test.S" "$work/"
docker run --rm -v "$work:/w" "$IMAGE" /bin/sh -c "apk add -q clang lld && cd /w &&
	clang --target=i386-none-elf -c -o pcid-test.o pcid-test.S &&
	ld.lld -m elf_i386 -N --image-base=0x100000 -Ttext=0x100000 -e _start -o pcid-test.elf pcid-test.o &&
	chown $(id -u):$(id -g) pcid-test.elf pcid-test.o"
rc=0
timeout 60 "$qemu" -accel tcg -cpu max -m 64 -display none -nodefaults -kernel "$work/pcid-test.elf" \
	-device isa-debug-exit,iobase=0xf4,iosize=4 || rc=$?
[ "$rc" = 33 ] || die "pcid-test.S stopped with exit $rc, not 33 (the step that fails: $((rc / 2)))"
echo "check: pcid-test.S: each TLB context has its own mappings, and INVLPG of a global page reaches each"

# Run until the time limit: exit 124 is the pass.
boots() {
	rc=0
	timeout 10 "$qemu" "$@" -display none -nodefaults -serial none -monitor none -m 1G -smp 4 \
		-accel tcg > "$work/boot.log" 2>&1 || rc=$?
	[ "$rc" = 124 ] || { cat "$work/boot.log" >&2; die "qemu-system-x86_64 $* stopped with exit $rc before the time limit"; }
	echo "check: qemu-system-x86_64 $* -smp 4 runs until the time limit"
}
boots -machine q35
boots -machine q35 -bios qboot.rom
boots -machine q35 -cpu max
boots -machine q35 -cpu max,svm=on -bios qboot.rom
echo "check: qemu-pcid $release linux-$arch: pcid passes"
