#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build qemu-system-loongarch64 for the boot check of tcg-loongarch64, and
# print its path. QEMU 8.2 of Ubuntu 24.04 boots no LoongArch kernel
# directly and cannot load an edk2 image of 16 MiB, so the check uses the
# QEMU source that PodUtils/static-pkgs publishes (pinned below).
#
#   kernels/linux/boot/qemu-loongarch.sh WORKDIR
#
# Needs: ninja, python3 with venv, pkg-config, glib 2 and pixman headers.
# Exit codes: 0 done, 1 the build failed, 2 a checksum is wrong, 64 usage.
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: $0 WORKDIR" >&2; exit 64; }
work="$1"
. "$(cd "$(dirname "$0")/../.." && pwd)/lib.sh"

QEMU_VERSION=11.1.3
QEMU_BASE=https://github.com/PodUtils/static-pkgs/releases/download/qemu-11.1.3
QEMU_SHA256=5a8289c7940dc77d3873c81a6c29ba3afe1446fc9d36e77fa1658cdbecb84b22
QEMU_SUB_SHA256=66a9481cb8330b35b886d2dc55ecacc27106574e104434210a8e07390dd1273b

dir="$work/qemu-$QEMU_VERSION"
bin="$dir/build/qemu-system-loongarch64"
if [ ! -x "$bin" ]; then
	src="$(fetch "$QEMU_BASE/qemu-$QEMU_VERSION.tar.xz" "$QEMU_SHA256")"
	sub="$(fetch "$QEMU_BASE/qemu-$QEMU_VERSION-subprojects.tar.xz" "$QEMU_SUB_SHA256")"
	rm -rf "$dir" && mkdir -p "$dir"
	tar -xJf "$src" -C "$dir" --strip-components=1
	tar -xJf "$sub" -C "$dir"
	log "QEMU $QEMU_VERSION: qemu-system-loongarch64" >&2
	(cd "$dir" && ./configure --target-list=loongarch64-softmmu --disable-docs \
		--disable-tools --disable-gtk --disable-sdl --disable-vnc --disable-opengl \
		--disable-werror >"$dir/configure.log" 2>&1 &&
		ninja -C build -j"${JOBS:-$(nproc)}" qemu-system-loongarch64 >"$dir/build.log" 2>&1) ||
		{ tail -n 20 "$dir"/configure.log "$dir"/build.log >&2; die "the QEMU build failed"; }
fi
printf '%s\n' "$bin"
