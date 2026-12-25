#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build one podos Linux kernel target (kernels/linux/targets/NAME.env)
# with the pinned LLVM toolchain (LLVM=1), check its .config against the
# podos fragments, boot it under QEMU, and collect the artifacts.
#
#   kernels/linux/build.sh TARGET [all|source|config|kernel|boot|dist]
#
# Steps (all: every step in this order; a target with PACKAGE=deb also
# installs its modules and builds Debian packages):
#   source  unpack or clone the pinned tree; apply the target's patches
#   config  base config, tree fragments, podos fragments; then check that
#           each option of a podos fragment is in .config as written, and
#           each rule of builtin.list (check-builtin.sh)
#   kernel  make the images of the target
#   boot    boot the image under QEMU (TCG) with a static /init that checks
#           the devices and file systems, then powers off (boot/check.sh)
#   dist    copy the images and the config to $OUT and write SHA256SUMS
#
# Variables: PODOS_WORK (default: .work/linux), PODOS_DL (download cache),
# OUT (default: $PODOS_WORK/out/TARGET), JOBS (default: nproc),
# PODOS_MARK (the mark of a test build in uname -v).
#
# Exit codes: 0 done, 1 a step failed, 2 a pin or a checksum is wrong,
# 3 the .config lacks an option of a podos fragment or a rule of
# builtin.list, 4 the boot check failed, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
target="${1:-}"
step="${2:-all}"
[ -n "$target" ] && [ -f "$here/targets/$target.env" ] || {
	echo "usage: $0 TARGET [all|source|config|kernel|boot|dist]; targets:" >&2
	(cd "$here/targets" && ls -- *.env | sed 's/\.env$//; s/^/  /') >&2
	exit 64
}
work="${PODOS_WORK:-$repo/.work/linux}"
. "$here/../lib.sh"
. "$here/targets/$target.env"
jobs="${JOBS:-$(nproc)}"
tools="$work/tools"
out="${OUT:-$work/out/$target}"
kout="$work/build/$target"
# An unpatched tree is shared by the targets that use it.
if [ -n "${PATCHES:-}" ]; then ksrc="$work/src/$SRC_NAME-$target"; else ksrc="$work/src/$SRC_NAME"; fi

# The mark in "uname -v" (#1.MARK): the first 8 digits of a SHA-256 over what
# podos puts into the build. The same inputs give the same mark, on each host.
# PODOS_MARK: another one, for a test build of a changed tree. A dot before it, and
# the same text in the version of the Debian package: the rules of that package take
# KBUILD_BUILD_VERSION from what follows the last "-" there. With another value the
# package gets a kernel that is linked again, not the one that booted.
mark="${PODOS_MARK:-$(cd "$here" && {
	cat "targets/$target.env" ../toolchain.env
	for f in ${FRAGMENTS:-}; do cat "fragments/$f"; done
	for f in ${PATCHES:-}; do cat "patches/$f"; done
} | sha256sum | cut -c1-8)}"

# The compiler: the pinned LLVM (LLVM=1), or with TOOLCHAIN=gcc in the
# target file the gcc of the host (no target uses it now).
if [ "${TOOLCHAIN:-llvm}" = gcc ]; then llvm=(); else llvm=("LLVM=$tools/llvm/bin/"); fi
# SYSROOT=debian13 (a UML binary links a C library): the pinned static C
# library of kernels/toolchain.env, not that of the build host (T-014).
sysroot=""
if [ -n "${SYSROOT:-}" ]; then
	[ "$SYSROOT" = debian13 ] && [ "${TOOLCHAIN:-llvm}" = llvm ] || die "SYSROOT=$SYSROOT needs SYSROOT=debian13 and LLVM" 64
	sysroot="$tools/sysroot-$SYSROOT"
	llvm+=("CC=$tools/llvm/bin/clang --sysroot=$sysroot")
fi

# check_ld: a UML binary is linked by clang as a program of the host, and clang
# takes ld from PATH. GNU ld 2.38 breaks the last link of vmlinux (T-104):
# 2.42 (Ubuntu 24.04) and 2.44 (Debian 13) give the same kernel.
check_ld() {
	local v
	v="$(ld --version 2>/dev/null | sed -nE '1s/^GNU ld .* ([0-9]+\.[0-9]+)[0-9.]*$/\1/p')" || true
	[ -n "$v" ] && [ "$(printf '%s\n' 2.42 "$v" | sort -V | sed -n 1p)" = 2.42 ] ||
		die "the link of $target needs GNU ld 2.42 or later as ld, and this host has ${v:-none}: build on Ubuntu 24.04 or Debian 13" 64
}

# ensure_sysroot: unpack the pinned packages of SYSROOT_DEBS once; the
# stamp holds their sums, so a new pin unpacks again.
ensure_sysroot() {
	local n u s f sums=""
	[ -n "$sysroot" ] || return 0
	check_ld
	for n in $SYSROOT_DEBS; do s="SYSROOT_${n}_SHA256"; sums="$sums ${!s}"; done
	[ "$(cat "$sysroot/.podos-sums" 2>/dev/null)" = "$sums" ] && return 0
	log "sysroot $SYSROOT: $SYSROOT_DEBS"
	rm -rf "$sysroot" && mkdir -p "$sysroot"
	for n in $SYSROOT_DEBS; do
		u="SYSROOT_${n}_URL" s="SYSROOT_${n}_SHA256"
		f="$(fetch "${!u}" "${!s}")"
		dpkg-deb -x "$f" "$sysroot" || die "cannot unpack $f"
	done
	printf '%s' "$sums" >"$sysroot/.podos-sums"
}

# use_openssl: Kconfig asks the openssl of the host what it can sign with
# (CONFIG_OPENSSL_SUPPORTS_ML_DSA). The answer goes into the configuration
# and, with CONFIG_IKCONFIG, into the kernel: two hosts then give two
# kernels. This openssl answers no list, and does all else as that of the host.
use_openssl() {
	local d="$work/openssl" real
	case ":$PATH:" in *":$d:"*) return ;; esac
	real="$(command -v openssl)" || return 0
	mkdir -p "$d"
	printf '#!/bin/sh\n[ "${1:-}" != list ] || exit 1\nexec "%s" "$@"\n' "$real" >"$d/openssl.new"
	chmod 755 "$d/openssl.new" && mv "$d/openssl.new" "$d/openssl"
	PATH="$d:$PATH"
}

# use_pahole: the pinned pahole first in PATH, for Kconfig (PAHOLE_VERSION)
# and for the BTF step of the link. merge_config.sh runs its own make, so
# PATH and not a PAHOLE= argument carries it.
use_pahole() {
	local p
	use_openssl
	p="$(ensure_pahole "$tools")"
	case ":$PATH:" in *":${p%/*}:"*) ;; *) PATH="${p%/*}:$PATH" ;; esac
	[ "$(pahole --version)" = "v$PAHOLE_VERSION" ] || die "pahole in PATH is not $PAHOLE_VERSION"
}

# The DWARF that BTF needs holds the source and build directories, and
# the build ID of vmlinux covers it: map them and the tools (the include
# directory of clang) to fixed names, so that the build ID does not depend
# on the build path. The host tools of the headers
# package (objtool, resolve_btfids) carry DWARF too: HOSTCFLAGS.
prefix_map="-ffile-prefix-map=$ksrc=/podos/src -ffile-prefix-map=$kout=/podos/build -ffile-prefix-map=$tools=/podos/tools"

make_k() {
	# LOCALVERSION= (empty): no "+" for a git tree off a tag; the release
	# is VERSION plus CONFIG_LOCALVERSION. RUSTC and BINDGEN name no tool,
	# so the rustc of the host does not reach .config (no target uses Rust).
	make -C "$ksrc" O="$kout" ARCH="$KARCH" "${llvm[@]}" LOCALVERSION= \
		RUSTC=podos-no-rustc BINDGEN=podos-no-bindgen \
		KCFLAGS="$prefix_map" KAFLAGS="$prefix_map" HOSTCFLAGS="$prefix_map" \
		KBUILD_BUILD_USER=podos KBUILD_BUILD_HOST=podos KBUILD_BUILD_VERSION="1.$mark" \
		KBUILD_BUILD_TIMESTAMP="$(LC_ALL=C date -u -d "@$SRC_EPOCH")" "$@"
}

step_source() {
	local f p sums
	# A changed patch list needs a fresh tree: patches do not unapply.
	sums="$(for p in ${PATCHES:-}; do sha256sum <"$here/patches/$p"; done | sha256sum)"
	if [ ! -f "$ksrc/Makefile" ] || [ "$(cat "$ksrc/.podos-patches" 2>/dev/null)" != "$sums" ]; then
		log "source $SRC_NAME ($SRC_KIND) into $ksrc"
		rm -rf "$ksrc" "$ksrc.tmp" && mkdir -p "$ksrc.tmp"
		case "$SRC_KIND" in
		tarball)
			f="$(fetch "$SRC_URL" "$SRC_SHA256")"
			tar -xJf "$f" -C "$ksrc.tmp" --strip-components=1
			;;
		git)
			git -C "$ksrc.tmp" init -q
			git -C "$ksrc.tmp" remote add origin "$SRC_URL"
			git -C "$ksrc.tmp" fetch -q --depth 1 origin "$SRC_COMMIT"
			git -C "$ksrc.tmp" checkout -q --detach FETCH_HEAD
			[ "$(git -C "$ksrc.tmp" rev-parse HEAD)" = "$SRC_COMMIT" ] ||
				die "$SRC_URL did not give $SRC_COMMIT" 2
			;;
		*) die "unknown SRC_KIND $SRC_KIND" ;;
		esac
		for p in ${PATCHES:-}; do
			log "patch $p"
			# -F0: patch would else put a hunk whose context differs at a
			# place that it guesses, and say nothing.
			patch -d "$ksrc.tmp" -p1 -F0 --forward --quiet <"$here/patches/$p" >"$ksrc.tmp/.podos-patch.log" 2>&1 ||
				die "patch does not apply with its exact context: $p: $(grep -m1 . "$ksrc.tmp/.podos-patch.log")"
		done
		rm -f "$ksrc.tmp/.podos-patch.log"
		printf '%s\n' "$sums" >"$ksrc.tmp/.podos-patches"
		mv "$ksrc.tmp" "$ksrc"
	fi
}

# check_config: each option that a podos fragment sets (a later fragment
# wins) must be in .config as written. Kconfig drops an option whose
# dependencies are not met without a word.
check_config() {
	local bad
	bad="$(cd "$here/fragments" && awk -v cfg="$kout/.config" '
		function key(l) {
			if (l ~ /^CONFIG_[A-Za-z0-9_]+=/) { sub(/=.*/, "", l); return l }
			if (l ~ /^# CONFIG_[A-Za-z0-9_]+ is not set$/) { l = substr(l, 3); sub(/ is not set$/, "", l); return l }
			return ""
		}
		function norm(l) { if (l ~ /=n$/) { sub(/=n$/, "", l); return "# " l " is not set" } return l }
		{ k = key($0) }
		k == "" { next }
		FILENAME != cfg { want[k] = norm($0); next }
		{ have[k] = $0 }
		END {
			for (k in want) {
				w = want[k]; h = (k in have) ? have[k] : "# " k " is not set"
				if (w ~ /^#/ ? h !~ /^#/ : w != h) print "  " w " (.config: " h ")"
			}
		}' $FRAGMENTS "$kout/.config" | sort)"
	if [ -n "$bad" ]; then
		echo "$kout/.config lacks what the podos fragments set:" >&2
		echo "$bad" >&2
		exit 3
	fi
}

step_config() {
	local frags=() f
	ensure_tools "$tools"
	ensure_sysroot
	use_pahole
	for f in ${TREE_FRAGMENTS:-}; do frags+=("$ksrc/$f"); done
	for f in $FRAGMENTS; do frags+=("$here/fragments/$f"); done
	# The output of another kernel version (its libbpf headers) breaks the
	# build of this one.
	[ "$(cat "$kout/.podos-src" 2>/dev/null)" = "$SRC_NAME" ] || rm -rf "$kout"
	mkdir -p "$kout"
	printf '%s\n' "$SRC_NAME" >"$kout/.podos-src"
	export ARCH="$KARCH"
	[ "${TOOLCHAIN:-llvm}" = gcc ] || export LLVM="$tools/llvm/bin/"
	log "config $target: $CONFIG_BASE + ${TREE_FRAGMENTS:-} + $FRAGMENTS"
	if [ "$CONFIG_BASE" = allnoconfig ]; then
		# allnoconfig with the fragments as KCONFIG_ALLCONFIG: what no
		# fragment asks for stays off.
		(cd "$ksrc" && scripts/kconfig/merge_config.sh -n -O "$kout" "${frags[@]}") >"$kout/merge.log"
	else
		make_k -s "$CONFIG_BASE"
		(cd "$ksrc" && scripts/kconfig/merge_config.sh -m -O "$kout" "$kout/.config" "${frags[@]}") >"$kout/merge.log"
		make_k -s olddefconfig
	fi
	check_config
	# The built-in guarantees of builtin.list, also where a base config
	# and not a fragment sets the option.
	"$here/check-builtin.sh" config "$target" "$kout/.config" || exit 3
	log "config $target: every podos option is set"
}

step_kernel() {
	ensure_tools "$tools"
	ensure_sysroot
	use_pahole
	# make does not see a new pahole: remove the output of the link
	# (vmlinux.unstripped, then vmlinux) so that the link runs again and
	# writes the BTF with this pahole.
	if [ "$(cat "$kout/.podos-pahole" 2>/dev/null)" != "$(cat "$tools/pahole/.podos-sums")" ]; then
		rm -f "$kout/vmlinux.unstripped" "$kout/vmlinux"
		cp "$tools/pahole/.podos-sums" "$kout/.podos-pahole"
	fi
	log "make $target: $MAKE_TARGETS (JOBS=$jobs)"
	{ make_k -s -j"$jobs" $MAKE_TARGETS 2>&1 1>&3 | tee "$kout/make.err" >&2; } 3>&1
	"$here/check-kfunc-btf.sh" "$kout/make.err" >&2 || die "a kfunc has no BTF (kernels/patches/pahole/)"
	if [ "${PACKAGE:-}" = deb ]; then
		rm -rf "$kout/modinst"
		make_k -s modules_install INSTALL_MOD_PATH="$kout/modinst" INSTALL_MOD_STRIP=1
	fi
	make_k -s kernelrelease
}

step_boot() {
	ensure_tools "$tools"
	ensure_sysroot
	# uml-smp has two modes: first the whole check of ptrace mode, for untrusted code.
	if [ "$target" = uml-smp ]; then
		UML_MODE=ptrace STUB_SRC="$ksrc/arch/um/kernel/skas/stub_exe.c" "$here/boot/check.sh" "$target" "$kout/$BOOT_IMAGE" "$work/boot-ptrace" "$tools/zig/zig" || exit 4
	fi
	MODDIR="$kout/modinst" STUB_SRC="$ksrc/arch/um/kernel/skas/stub_exe.c" "$here/boot/check.sh" "$target" "$kout/$BOOT_IMAGE" "$work/boot" "$tools/zig/zig" || exit 4
}

step_dist() {
	local i n u s harch hsr march
	rm -rf "$out" && mkdir -p "$out"
	# An ELF image (vmlinux, the UML binary) keeps .BTF and loses the DWARF
	# that pahole read: the DWARF only makes the file large (T-035).
	for i in $IMAGES; do
		n="${i##*/}"
		if [ "$(head -c 4 "$kout/$i" | od -An -tx1 | tr -d ' ')" = 7f454c46 ]; then
			"$tools/llvm/bin/llvm-objcopy" --strip-debug "$kout/$i" "$out/$n" || die "cannot strip $i"
		else
			cp "$kout/$i" "$out/$n"
		fi
	done
	cp "$kout/.config" "$out/config"
	# Other files of the build that a host needs (EXTRA_DIST of the target).
	for i in ${EXTRA_DIST:-}; do cp "$kout/$i" "$out/${i##*/}"; done
	# The numbers of the bench of a UML boot check (boot/check.sh).
	[ ! -f "$work/boot/$target/bench.txt" ] || cp "$work/boot/$target/bench.txt" "$out/bench.txt"
	[ ! -f "$work/boot-ptrace/$target/bench.txt" ] || cat "$work/boot-ptrace/$target/bench.txt" >>"$out/bench.txt"
	for i in ${STATIC_IMAGES:-}; do
		READELF="$tools/llvm/bin/llvm-readelf" "$repo/scripts/check-static.sh" "$out/$i" ||
			die "$i is not static"
	done
	if [ "${PACKAGE:-}" = deb ]; then
		# bindeb-pkg writes the packages beside the output directory. It
		# needs debhelper. -d: the declared build dependencies are those of
		# Debian; the pinned tools of this script replace them. With
		# DEBUG_INFO the package splits the DWARF into a -dbg package,
		# which podos does not ship.
		rm -f "$work/build"/linux-*.deb "$work/build"/linux-upstream_* "$work/build"/*.buildinfo "$work/build"/*.changes
		# The host programs of the headers package: static programs for the
		# target (patch install-extmod-build), not programs of the build
		# host (T-040).
		case "$KARCH" in
		x86) harch=amd64 ;;
		arm64) harch=arm64 ;;
		*) die "no static host programs for KARCH=$KARCH" 64 ;;
		esac
		hsr="$(ensure_host_sysroot "$tools" "$harch")"
		EXTMOD_HOSTCC="$(host_cc "$tools" "$harch")" \
			EXTMOD_HOSTPKG_CONFIG="env PKG_CONFIG_LIBDIR=$hsr/usr/lib/pkgconfig PKG_CONFIG_SYSROOT_DIR=$hsr pkg-config --static" \
			make_k -s -j"$jobs" bindeb-pkg KDEB_PKGVERSION="$(make_k -s kernelrelease)-1.$mark" \
			KDEB_SOURCENAME="${DEB_SOURCENAME:-linux-podos}" KDEB_CHANGELOG_DIST=podos KDEB_COMPRESS=xz \
			SOURCE_DATE_EPOCH="$SRC_EPOCH" KDEB_NO_LIBC_DEV=1 \
			DPKG_FLAGS=-d
		rm -f "$work/build"/linux-image-*-dbg_*.deb
		mv "$work/build"/linux-image-*.deb "$work/build"/linux-headers-*.deb "$out/"
		rm -rf "$work/build/headers-check" && mkdir -p "$work/build/headers-check"
		dpkg-deb -x "$out"/linux-headers-*.deb "$work/build/headers-check"
		find "$work/build/headers-check" -type f -exec sh -c '[ "$(head -c 4 "$1" | tail -c 3)" = ELF ]' _ {} \; -print0 |
			xargs -0 -r env READELF="$tools/llvm/bin/llvm-readelf" "$repo/scripts/check-static.sh" ||
			die "the headers package holds a program that is not static"
		[ -z "$(find "$work/build/headers-check" -name '.tmp_*')" ] ||
			die "the headers package holds a temporary file of kbuild (.tmp_*, T-220)"
		rm -rf "$work/build/headers-check"
		rm -f "$work/build"/*.buildinfo "$work/build"/*.changes
	fi
	{
		echo "target $target: $TARGET_DESC"
		echo "release $(make_k -s kernelrelease)"
		echo "mark $mark (uname -v: #1.$mark)"
		case "$SRC_KIND" in
		tarball) echo "source $SRC_URL sha256 $SRC_SHA256" ;;
		git) echo "source $SRC_URL commit $SRC_COMMIT" ;;
		esac
		inputs=("targets/$target.env")
		for f in $FRAGMENTS; do inputs+=("fragments/$f"); done
		for f in ${PATCHES:-}; do inputs+=("patches/$f"); done
		[ -z "${HOST_NOTES:-}" ] || inputs+=("targets/$HOST_NOTES")
		(cd "$here" && sha256sum "${inputs[@]}")
		if [ "${TOOLCHAIN:-llvm}" = gcc ]; then gcc --version | sed -n 1p; else "$tools/llvm/bin/clang" --version | sed -n 1p; fi
		echo "pahole ${PAHOLE_URL##*/} sha256 $PAHOLE_SHA256"
		[ "${PACKAGE:-}" != deb ] || echo "host programs ${ZLIB_URL##*/} sha256 $ZLIB_SHA256 ${ELFUTILS_URL##*/} sha256 $ELFUTILS_SHA256"
		(cd "$here/.." && sha256sum patches/pahole/*.patch)
		if [ -n "$sysroot" ]; then
			for n in $SYSROOT_DEBS; do u="SYSROOT_${n}_URL" s="SYSROOT_${n}_SHA256"; echo "sysroot ${!u##*/} sha256 ${!s}"; done
		fi
	} >"$out/BUILDINFO.txt"
	# The manifest of the target (roles, hashes, linking, vCPU limit,
	# tuning); the release lists its own hash in SHA256SUMS.
	# A kernel manifest needs the record of the boot step (T-085).
	march="$(grep -oE -- " -m(arch|cpu)=[^ ]+" "$kout/init/.main.o.cmd" | sort -u | tr -d "\n")" || march=""
	BOOT_RECORD="$work/boot/$target/record.txt" BOOT_BUILT="$kout/$BOOT_IMAGE" KERNEL_MARCH="$march" \
		HOST_NOTES="${HOST_NOTES:+$here/targets/$HOST_NOTES}" python3 -I "$here/artifact.py" "$out" "$target" "$(make_k -s kernelrelease)" "$KARCH" \
		"${BOOT_IMAGE##*/}" "$([ -n "${STATIC_IMAGES:-}" ] && echo static || echo none)" "$TARGET_DESC" ||
		die "cannot write artifact.json"
	(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
	log "artifacts of $target in $out"
	cat "$out/SHA256SUMS"
}

case "$step" in
all) step_source; step_config; step_kernel; step_boot; step_dist ;;
source) step_source ;;
config) step_config ;;
kernel) step_kernel ;;
boot) step_boot ;;
dist) ensure_tools "$tools"; ensure_sysroot; use_pahole; step_dist ;;
*) echo "usage: $0 TARGET [all|source|config|kernel|boot|dist]" >&2; exit 64 ;;
esac
