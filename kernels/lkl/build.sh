#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build the Linux Kernel Library (LKL) of podos: a static liblkl.a and its
# headers for x86_64 musl, HZ=100, from the pinned Linux of kernel.org
# (pin.env) plus LKL_LINUX_PATCHES and patches/, which hold the port of
# lkl/linux to it, with the pinned LLVM.
#
#   kernels/lkl/build.sh [all|toolchain|source|lib|smoke|check|dist]  (default: all)
#
# Steps:
#   toolchain  LLVM (kernels/toolchain.env) and a musl sysroot: musl-dev and
#              linux-libc-dev of the pinned Debian snapshot, with the
#              compiler-rt start files and builtins of the LLVM release
#   source     fetch LKL_SRC_URL (checked) and apply patches/
#   lib        liblkl.a with arch/lkl defconfig plus lkl.config
#   smoke      link smoke.c static against liblkl.a, boot LKL, call getpid
#   check      the tests of LKL as static programs (check.sh)
#   dist       liblkl.a (no debug info), headers.tar.gz, config,
#              BUILDINFO.txt, artifact.json and SHA256SUMS in $OUT
#
# Variables: PODOS_WORK (default .work/lkl), PODOS_DL, OUT, JOBS.
# Exit codes: 0 done, 1 a step or a test failed, 2 a pin or a
# checksum is wrong, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${PODOS_WORK:-$repo/.work/lkl}"
. "$here/../lib.sh"
. "$here/pin.env"
out="${OUT:-$work/out}"
tools="$work/tools"
src="$work/src"
sr="$tools/sysroot-musl"
jobs="${JOBS:-$(nproc)}"
llvm="$tools/llvm"

# cc_musl: the clang driver for static x86_64 musl programs.
cc_musl=("$llvm/bin/clang" --target=x86_64-linux-musl "--sysroot=$sr" -resource-dir "$sr/clang"
	-static -fuse-ld=lld -rtlib=compiler-rt -unwindlib=none)

step_toolchain() {
	local f d t sums="$MUSL_DEV_AMD64_SHA256 $SYSROOT_LINUX_LIBC_DEV_SHA256 $LLVM_SHA256"
	ensure_tools "$tools"
	[ "$(cat "$sr/.podos-sums" 2>/dev/null)" = "$sums" ] && return 0
	log "musl sysroot: musl-dev, linux-libc-dev, compiler-rt"
	rm -rf "$sr" "$sr.tmp" && mkdir -p "$sr.tmp/x"
	f="$(fetch "$MUSL_DEV_AMD64_URL" "$MUSL_DEV_AMD64_SHA256")"
	dpkg-deb -x "$f" "$sr.tmp/x" || die "cannot unpack $f"
	f="$(fetch "$SYSROOT_LINUX_LIBC_DEV_URL" "$SYSROOT_LINUX_LIBC_DEV_SHA256")"
	dpkg-deb -x "$f" "$sr.tmp/x" || die "cannot unpack $f"
	# The layout of the clang musl driver: usr/include and usr/lib. The
	# uapi headers of Debian are relative symbolic links: copy their targets.
	mkdir -p "$sr.tmp/usr/include" "$sr.tmp/usr/lib"
	cp -a "$sr.tmp/x/usr/include/x86_64-linux-musl/." "$sr.tmp/usr/include/"
	cp -a "$sr.tmp/x/usr/lib/x86_64-linux-musl/." "$sr.tmp/usr/lib/"
	cp -RL "$sr.tmp/x/usr/include/linux" "$sr.tmp/x/usr/include/asm-generic" "$sr.tmp/usr/include/"
	cp -RL "$sr.tmp/x/usr/include/x86_64-linux-gnu/asm" "$sr.tmp/usr/include/asm"
	rm -rf "$sr.tmp/x"
	# compiler-rt of the LLVM release does not depend on the C library.
	d="$sr.tmp/clang/lib/x86_64-unknown-linux-musl"
	mkdir -p "$d"
	ln -s "$llvm/lib/clang/$(ls "$llvm/lib/clang")/include" "$sr.tmp/clang/include"
	for t in libclang_rt.builtins.a clang_rt.crtbegin.o clang_rt.crtend.o; do
		cp "$llvm/lib/clang"/*/lib/x86_64-unknown-linux-gnu/"$t" "$d/" || die "no $t in the LLVM release"
	done
	printf '%s' "$sums" >"$sr.tmp/.podos-sums"
	mv "$sr.tmp" "$sr"
}

# The patches in their order, as paths from kernels/.
patches=()
for p in $LKL_LINUX_PATCHES; do patches+=("linux/patches/$p"); done
for p in "$here"/patches/*.patch; do patches+=("lkl/patches/${p##*/}"); done

step_source() {
	local f p sums
	# A changed patch needs a fresh tree: patches do not unapply.
	sums="$(cd "$here/.." && sha256sum "${patches[@]}" | sha256sum)"
	if [ "$(cat "$src/.podos-patches" 2>/dev/null)" != "$sums" ]; then
		log "source ${LKL_SRC_URL##*/} into $src"
		f="$(fetch "$LKL_SRC_URL" "$LKL_SRC_SHA256")"
		rm -rf "$src" "$src.tmp" && mkdir -p "$src.tmp"
		tar -xJf "$f" -C "$src.tmp" --strip-components=1
		for p in "${patches[@]}"; do
			patch -d "$src.tmp" -p1 --forward --quiet <"$here/../$p" || die "patch does not apply: $p"
		done
		printf '%s\n' "$sums" >"$src.tmp/.podos-patches"
		mv "$src.tmp" "$src"
	fi
	log "source: ${LKL_SRC_URL##*/} with LKL of $LKL_COMMIT"
}

make_lkl() {
	# The kernel part of liblkl.a takes the time, user and host of the
	# banner from these variables: the same bytes on each host. RUSTC and
	# BINDGEN name no tool, so the rustc of the host does not reach .config.
	KBUILD_BUILD_USER=podos KBUILD_BUILD_HOST=podos KBUILD_BUILD_VERSION=1 \
		KBUILD_BUILD_TIMESTAMP="$(LC_ALL=C date -u -d "@$LKL_EPOCH")" \
		make -C "$src/tools/lkl" -j"$jobs" LLVM="$llvm/bin/" CROSS_COMPILE=x86_64-linux-musl \
		SYSROOT="$sr" KCONFIG=podos_defconfig RUSTC=podos-no-rustc BINDGEN=podos-no-bindgen \
		LDFLAGS="-resource-dir $sr/clang -rtlib=compiler-rt -unwindlib=none -static -fuse-ld=lld" "$@"
}

step_lib() {
	local def="$src/arch/lkl/configs/podos_defconfig"
	cat "$src/arch/lkl/configs/defconfig" "$here/lkl.config" >"$def.new"
	# tools/lkl makes .config only when there is none.
	cmp -s "$def.new" "$def" || rm -f "$src/.config"
	mv "$def.new" "$def"
	log "liblkl.a (JOBS=$jobs)"
	make_lkl "$src/tools/lkl/liblkl.a"
	grep -qx 'CONFIG_HZ=100' "$src/.config" || die "the LKL .config has no CONFIG_HZ=100"
	grep -qx 'CONFIG_DEBUG_INFO_NONE=y' "$src/.config" || die "the LKL .config builds debug info"
	grep -qx '# CONFIG_KALLSYMS_ALL is not set' "$src/.config" || die "the LKL .config keeps the names of data symbols"
}

step_smoke() {
	local bin="$work/smoke" line
	"${cc_musl[@]}" -O2 -I"$src/tools/lkl/include" -o "$bin" "$here/smoke.c" "$src/tools/lkl/liblkl.a" ||
		die "cannot link the smoke program"
	READELF="$llvm/bin/llvm-readelf" "$repo/scripts/check-static.sh" "$bin" >/dev/null ||
		die "the smoke program is not static"
	line="$(timeout 120 "$bin" 2>"$work/smoke.log" | grep '^lkl-getpid ' || true)"
	case "$line" in
	"lkl-getpid 1 "*)
		# The time per call varies with the host: the log keeps it, the
		# dist files do not.
		echo "smoke: $line (pid 1, ns per call): pass"
		echo "smoke: getpid through LKL gives pid 1: pass" >"$work/smoke.txt"
		;;
	*) tail -n 20 "$work/smoke.log" >&2; die "smoke: no line \"lkl-getpid 1\" (got '${line:-none}')" ;;
	esac
}

step_check() {
	"$here/check.sh" "$llvm" "$sr" "$src/tools/lkl" "$src/tools/lkl/include" "$src/tools/lkl/liblkl.a" "$work/check"
}

step_dist() {
	local inc="$src/tools/lkl/include"
	rm -rf "$out" && mkdir -p "$out"
	# No debug info: the host library part (tools/lkl, -g) holds the
	# build path in it.
	"$llvm/bin/llvm-strip" --strip-debug -o "$out/liblkl.a" "$src/tools/lkl/liblkl.a"
	"$llvm/bin/llvm-ranlib" -D "$out/liblkl.a"
	tar -C "$inc" --sort=name --mtime="@$LKL_EPOCH" --owner=0 --group=0 --numeric-owner \
		--exclude='*.cmd' --exclude=.gitignore -cf - . | gzip -n -9 >"$out/headers.tar.gz"
	cp "$src/.config" "$out/config"
	{
		echo "source $LKL_SRC_URL sha256 $LKL_SRC_SHA256"
		echo "lkl https://github.com/lkl/linux commit $LKL_COMMIT, ported by patches/0001"
		(cd "$here/.." && sha256sum lkl/{pin.env,lkl.config,smoke.c,check.sh,virtio-race.c,kallsyms.c} "${patches[@]}")
		"$llvm/bin/clang" --version | sed -n 1p
		echo "musl-dev ${MUSL_DEV_AMD64_URL##*/} sha256 $MUSL_DEV_AMD64_SHA256"
		cat "$work/smoke.txt" "$work/check/check.txt"
	} >"$out/BUILDINFO.txt"
	python3 -I "$repo/kernels/linux/artifact.py" "$out" lkl "$(make -s -C "$src" kernelversion)" \
		lkl liblkl.a static "x86_64 musl: a static Linux Kernel Library (liblkl.a), HZ=100" ||
		die "cannot write artifact.json"
	(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
	log "artifacts in $out"
	cat "$out/SHA256SUMS"
}

case "${1:-all}" in
all) step_toolchain; step_source; step_lib; step_smoke; step_check; step_dist ;;
toolchain) step_toolchain ;;
source) step_source ;;
lib) step_lib ;;
smoke) step_smoke ;;
check) step_check ;;
dist) step_dist ;;
*) echo "usage: $0 [all|toolchain|source|lib|smoke|check|dist]" >&2; exit 64 ;;
esac
