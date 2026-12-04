#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build arm64emu-user (the program arm64chroot, an arm64 user-mode emulator
# with its own containment of paths) from source, static, for one host
# architecture.
#
#   hypervisors/arm64emu-user/build.sh ARCH [OUT]
#
# ARCH is amd64 or arm64. The build runs on an x86_64 host (the pinned LLVM
# and Zig are x86_64 builds); arm64 is a cross build. The Makefile of
# upstream compiles with the tools of kernels/toolchain.env:
#   amd64  the pinned clang and ld.lld with the musl sysroot of
#          ensure_musl_sysroot and the compiler-rt builtins and crtbegin
#          objects of the LLVM release (as kernels/lkl); the JIT of x86_64
#          asks for __builtin_cpu_supports, which compiler-rt serves
#   arm64  zig cc for aarch64-linux-musl (as the arm64 programs of
#          kernels/linux/boot): the LLVM release has no compiler-rt for
#          aarch64, and Zig brings musl and its compiler-rt for the target
# OUT (default .work/hypervisors/arm64emu-user/ARCH) gets:
#   arm64emu-user-VERSION-linux-ARCH.tar.gz  ./bin/arm64chroot,
#                       ./share/licenses/arm64emu-user/{LICENSE,NOTICE}
#   arm64emu-user-VERSION.tar.xz             git archive of the commit
#   BUILDINFO.txt, SHA256SUMS
# BUILDINFO.txt has a line "build-flags: ..." (hypervisors/artifact.py).
# hypervisors/arm64emu-user/check.sh checks a build on its host.
# Exit codes: 0 built, 1 a step failed, 2 a pin is wrong, 64 usage.
set -euo pipefail

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 amd64|arm64 [OUT]" >&2; exit 64; }
arch=$1
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${PODOS_WORK:-$repo/.work/hypervisors}"
. "$repo/kernels/lib.sh"
. "$here/pin.env"
case $arch in
amd64) ztriple=x86_64-linux-musl machine='X86-64' ;;
arm64) ztriple=aarch64-linux-musl machine='AArch64' ;;
*) die "unknown arch $arch" 64 ;;
esac
[ "$(uname -m)" = x86_64 ] || die "build on an x86_64 host (the pinned Zig is x86_64)" 64
out="${2:-$work/arm64emu-user/$arch}"
tools="$work/tools"
src="$work/arm64emu-user/src"
jobs="${JOBS:-2}"

source_tree() {
	if [ ! -d "$src/.git" ]; then
		log "fetch $A64_REPO $A64_COMMIT"
		rm -rf "$src.tmp" && mkdir -p "$src.tmp"
		git -C "$src.tmp" init -q
		git -C "$src.tmp" remote add origin "$A64_REPO"
		git -C "$src.tmp" fetch -q --depth 1 origin "$A64_COMMIT"
		git -C "$src.tmp" -c advice.detachedHead=false checkout -q FETCH_HEAD
		mv "$src.tmp" "$src"
	fi
	[ "$(git -C "$src" rev-parse HEAD)" = "$A64_COMMIT" ] || die "$src is not at $A64_COMMIT" 2
}

ensure_tools "$tools"
source_tree
llvm="$tools/llvm"
zig="$tools/zig/zig"
cflags="$A64_CFLAGS -ffile-prefix-map=SRC=/build/arm64emu-user"
ldflags="-static -s"
if [ "$arch" = amd64 ]; then
	sr="$(ensure_musl_sysroot "$tools" amd64)"
	# The resource directory of clang: its headers and the compiler-rt of
	# the LLVM release (independent of the C library) as the musl runtime.
	rd="$work/arm64emu-user/clang-amd64"
	rm -rf "$rd" && mkdir -p "$rd/lib/x86_64-unknown-linux-musl"
	ln -s "$llvm/lib/clang/${LLVM_VERSION%%.*}/include" "$rd/include"
	for f in libclang_rt.builtins.a clang_rt.crtbegin.o clang_rt.crtend.o; do
		cp "$llvm/lib/clang/${LLVM_VERSION%%.*}/lib/x86_64-unknown-linux-gnu/$f" "$rd/lib/x86_64-unknown-linux-musl/" ||
			die "no $f in the LLVM release"
	done
	cc="LLVM/bin/clang --target=x86_64-linux-musl --sysroot=SYSROOT -resource-dir RESOURCE"
	ldflags="$ldflags -fuse-ld=lld -rtlib=compiler-rt -unwindlib=none"
	# The 16-byte atomics of the guest (CASP, the 128-bit exclusives) as
	# CMPXCHG16B in line: musl has no libatomic, and a lock would not be
	# atomic against the 8-byte accesses of other threads.
	cflags="$cflags -mcx16"
	build_cc="${cc//LLVM/$llvm}"
	build_cc="${build_cc//SYSROOT/$sr}"
	build_cc="${build_cc//RESOURCE/$rd}"
else
	# An explicit target: zig cc takes the baseline CPU of the target, not
	# the CPU of this host. The cache of Zig stays in the work directory.
	export ZIG_GLOBAL_CACHE_DIR="$work/arm64emu-user/zig-cache" ZIG_LOCAL_CACHE_DIR="$work/arm64emu-user/zig-cache"
	cc="ZIG cc -target $ztriple"
	build_cc="${cc//ZIG/$zig}"
fi
SOURCE_DATE_EPOCH="$(git -C "$src" log -1 --format=%ct)"
export SOURCE_DATE_EPOCH
log "make arm64chroot for $ztriple (jobs $jobs)"
rm -rf "$src/build" "$src/arm64chroot"
CFLAGS="${cflags//SRC/$src}" LDFLAGS="$ldflags" make -C "$src" -j"$jobs" CC="$build_cc" arm64chroot

rm -rf "$out" && mkdir -p "$out/stage/bin" "$out/stage/share/licenses/arm64emu-user"
install -m 0755 "$src/arm64chroot" "$out/stage/bin/arm64chroot"
install -m 0644 "$src/LICENSE" "$src/NOTICE" "$out/stage/share/licenses/arm64emu-user/"
READELF="$llvm/bin/llvm-readelf" "$repo/scripts/check-static.sh" "$out/stage/bin/arm64chroot" >/dev/null ||
	die "arm64chroot is not static"
"$llvm/bin/llvm-readelf" -h "$out/stage/bin/arm64chroot" | grep "Machine:.*$machine" >/dev/null ||
	die "arm64chroot is not an $machine program"
tar -C "$out/stage" --sort=name --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner -cf - . |
	gzip -n -9 >"$out/arm64emu-user-$A64_VERSION-linux-$arch.tar.gz"
rm -rf "$out/stage"
git -C "$src" archive --prefix="arm64emu-user-$A64_VERSION/" "$A64_COMMIT" | xz -T1 -9 >"$out/arm64emu-user-$A64_VERSION.tar.xz"
{
	echo "arm64emu-user $A64_VERSION commit $A64_COMMIT for $ztriple"
	# The paths of this host as names: LLVM, ZIG, SYSROOT (musl), RESOURCE
	# (the clang resource directory with compiler-rt), SRC the tree.
	echo "build-flags: make arm64chroot CC='$cc' CFLAGS='$cflags' LDFLAGS='$ldflags' (the Makefile appends its own CFLAGS and -lm -lpthread); SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH"
	(cd "$here" && sha256sum pin.env build.sh)
	if [ "$arch" = amd64 ]; then
		"$llvm/bin/clang" --version | head -1
		cat "$sr/.podos-sums"; echo " (musl-dev, linux-libc-dev)"
	else
		echo "zig $("$zig" version) ($ZIG_SHA256)"
		"$zig" cc --version | head -1
	fi
} >"$out/BUILDINFO.txt"
(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
log "artifacts in $out"
cat "$out/SHA256SUMS"
