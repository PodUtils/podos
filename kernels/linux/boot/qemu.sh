#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Fetch the static QEMU of a podos release (qemu.env) for the host, and
# print the path of its system emulator for GUEST. The emulator and the
# data archive (firmware, option ROMs, keymaps) go into one directory, so
# the emulator finds its data at bin/../share/qemu with no -L. Each archive
# is fetched and unpacked once; the SHA-256 is checked on each call.
#
#   kernels/linux/boot/qemu.sh GUEST WORKDIR
#
#   GUEST    x86_64, aarch64, riscv64, loongarch64, ppc64 or s390x
#   WORKDIR  holds WORKDIR/qemu-RELEASE-ARCH (and WORKDIR/dl, if PODOS_DL
#            is not set)
#
# Exit codes: 0 done, 1 a fetch or unpack failed, 2 a checksum is wrong,
# 64 usage or an unknown GUEST or host.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 GUEST WORKDIR" >&2; exit 64; }
guest="$1" work="$2"
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../../lib.sh"
. "$here/qemu.env"

case "$(uname -m)" in
x86_64) arch=amd64 ;;
aarch64 | arm64) arch=arm64 ;;
*) die "no podos QEMU for the host $(uname -m)" 64 ;;
esac
case "$guest" in
x86_64 | aarch64 | riscv64 | loongarch64 | ppc64 | s390x) ;;
*) die "no podos QEMU for the guest $guest" 64 ;;
esac

ARCH="${arch^^}"
dir="$work/qemu-$QEMU_RELEASE-$arch"
mkdir -p "$dir"

# unpack VAR MEMBER: fetch the asset of VAR_URL (VAR_SHA256), and unpack
# MEMBER of it into $dir, unless the stamp holds the same sum.
unpack() {
	local url sum f stamp
	url="${1}_URL" sum="${1}_SHA256"
	url="${!url:?}" sum="${!sum:?}"
	f="$(fetch "$url" "$sum")"
	stamp="$dir/.${url##*/}.sha256"
	[ "$(cat "$stamp" 2>/dev/null)" != "$sum" ] || [ ! -e "$dir/$2" ] || return 0
	log "podos QEMU $QEMU_VERSION ($QEMU_RELEASE): ${url##*/}" >&2
	rm -rf "$dir/.tmp" && mkdir -p "$dir/.tmp"
	tar -xzf "$f" -C "$dir/.tmp" "$2" || die "cannot unpack $2 of ${url##*/}"
	cp -a "$dir/.tmp/." "$dir/"
	rm -rf "$dir/.tmp"
	printf '%s' "$sum" >"$stamp"
}

unpack "QEMU_DATA_$ARCH" ./share/qemu
unpack "QEMU_SYSTEM_${guest^^}_$ARCH" "./bin/qemu-system-$guest"
bin="$dir/bin/qemu-system-$guest"
[ -x "$bin" ] || die "no $bin"
printf '%s\n' "$bin"
