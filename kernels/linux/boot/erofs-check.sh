#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The EROFS mount check of a UML kernel (T-041): mount a compressed erofs
# image in UML, as podvm's uml rung does, and use it as a root.
#
#   kernels/linux/boot/erofs-check.sh UML IMAGE.erofs WORKDIR [ZIG]
#
# UML gets IMAGE read-only (ubd0r=) and an initramfs whose static /init
# (erofs-init.c) mounts it as erofs, puts a tmpfs upper over it in an
# overlay, reads /etc/os-release, writes a marker to the upper layer and
# runs /bin/sh of the image in a chroot, then powers off. A /bin/sh for
# another architecture (the arm64 unkernel images) is read in full, not
# run; the pass line says so. The check
# passes when the console shows PODOS-EROFS-OK, UML stops on the
# power-off within $BOOT_TIMEOUT seconds (default 120), IMAGE keeps its
# SHA-256, and no UML process of the run is left. Without ZIG the
# script fetches the pinned Zig (kernels/toolchain.env) into WORKDIR.
# UML_ARGS adds arguments for UML (for example "seccomp=on ncpus=2").
# Exit codes: 0 pass, 1 fail, 3 the kernel lacks the decoder of the
# algorithm of IMAGE, 64 usage.
set -euo pipefail

[ $# -eq 3 ] || [ $# -eq 4 ] || { echo "usage: $0 UML IMAGE.erofs WORKDIR [ZIG]" >&2; exit 64; }
uml="$(realpath "$1")" image="$(realpath "$2")" work="$(realpath -m "$3")" zig="${4:-}"
here="$(cd "$(dirname "$0")" && pwd)"
timeout_s="${BOOT_TIMEOUT:-120}"
name="${image##*/}"
dir="$work/erofs-$name"
[ -x "$uml" ] || { echo "erofs check: no executable UML kernel $1" >&2; exit 64; }
[ -f "$image" ] || { echo "erofs check: no image $2" >&2; exit 64; }

if [ -z "$zig" ]; then
	. "$here/../../lib.sh"
	if [ ! -x "$work/zig/zig" ]; then
		f="$(fetch "$ZIG_URL" "$ZIG_SHA256")"
		rm -rf "$work/zig" && mkdir -p "$work/zig"
		tar -xJf "$f" -C "$work/zig" --strip-components=1
	fi
	zig="$work/zig/zig"
fi

rm -rf "$dir" && mkdir -p "$dir/root"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/root/init" "$here/erofs-init.c"
# The initramfs runs in the guest: it must be static. check-static.sh
# picks llvm-readelf or readelf when READELF is not set.
"$here/../../../scripts/check-static.sh" "$dir/root/init" >/dev/null || exit 1
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) |
	gzip -9n >"$dir/init.cpio.gz"

sum0="$(sha256sum <"$image" | cut -d' ' -f1)"
echo "erofs check $name: $uml, image sha256 $sum0"
set +e
t0=$(date +%s%N)
# shellcheck disable=SC2086
timeout -k 10 "$timeout_s" "$uml" mem=512M ${UML_ARGS:-} ubd0r="$image" initrd="$dir/init.cpio.gz" \
	con0=fd:0,fd:1 con=null panic=-1 </dev/null >"$dir/console.log" 2>&1
rc=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
set -e

# No UML process of this run may stay: each one has the initramfs path of
# this run on its command line.
left="$(pgrep -f -- "initrd=$dir/init.cpio.gz" || true)"
if [ -n "$left" ]; then
	pkill -9 -f -- "initrd=$dir/init.cpio.gz" || true
	echo "erofs check $name: fail: UML processes left after the run: $(echo "$left" | tr '\n' ' ')" >&2
	exit 1
fi
sum1="$(sha256sum <"$image" | cut -d' ' -f1)"
if [ "$sum0" != "$sum1" ]; then
	echo "erofs check $name: fail: the image changed (sha256 $sum0, now $sum1)" >&2
	exit 1
fi
grep -a 'PODOS-EROFS\|erofs' "$dir/console.log" | tr -d '\r' || true

# The kernel names an algorithm that it cannot decode (fs/erofs): the
# numbers of Z_EROFS_COMPRESSION_* in erofs_fs.h.
alg="$(tr -d '\r' <"$dir/console.log" | sed -n "s/.*erofs.*algorithm \([0-9]*\) isn't enabled.*/\1/p" | head -n 1)"
if [ -n "$alg" ]; then
	case "$alg" in 0) an=LZ4 ;; 1) an=LZMA ;; 2) an=DEFLATE ;; 3) an=Zstd ;; *) an=unknown ;; esac
	echo "erofs check $name: fail: missing decoder: the kernel lacks EROFS algorithm $alg ($an) of $name (CONFIG_EROFS_FS_ZIP_*)" >&2
	exit 3
fi
if grep -aq 'PODOS-EROFS-OK' "$dir/console.log"; then
	if [ "$rc" != 0 ]; then
		echo "erofs check $name: fail: /init passed, but UML did not power off (exit $rc after $ms ms)" >&2
		exit 1
	fi
	if grep -aq 'PODOS-EROFS-EXEC ' "$dir/console.log"; then
		run="ran /bin/sh of the image"
	elif m="$(grep -ao 'PODOS-EROFS-NOEXEC .* ELF machine [0-9]*' "$dir/console.log" | head -n 1)"; then
		# A foreign program (the arm64 unkernel images on x86_64 UML):
		# /init read all its bytes through the decoder, but cannot run it.
		run="read all of /bin/sh, no exec: ELF machine ${m##* }"
	else
		echo "erofs check $name: fail: /init gave no exec line" >&2
		exit 1
	fi
	echo "erofs check $name: pass in $ms ms from start to power-off; os-release read, $run; image sha256 unchanged"
	exit 0
fi
echo "erofs check $name: fail after $ms ms (UML exit $rc); the last console lines:" >&2
tail -n 30 "$dir/console.log" >&2
exit 1
