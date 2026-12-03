# SPDX-License-Identifier: 0BSD
# Shared helpers of the podos kernel builds, sourced (bash). The caller
# sets $work (work directory) and may set PODOS_DL (download cache).
# shellcheck shell=bash

kernels_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$kernels_dir/toolchain.env"

log() { printf '=== [%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die() { echo "${0##*/}: $*" >&2; exit "${2:-1}"; }

# fetch URL SHA256: download into the cache once, check the sum each time,
# and print the path. Exit 2 on a wrong sum.
fetch() {
	local url="$1" sum="$2" dl="${PODOS_DL:-$work/dl}" f
	f="$dl/${url##*/}"
	mkdir -p "$dl"
	if [ ! -f "$f" ]; then
		curl -qfsSL --retry 4 --retry-delay 5 -o "$f.part" "$url" || die "download failed: $url"
		mv "$f.part" "$f"
	fi
	echo "$sum  $f" | sha256sum -c --quiet - >/dev/null 2>&1 ||
		die "sha256 of $f is not $sum" 2
	printf '%s\n' "$f"
}

# ensure_tools DIR: clang (LLVM), Zig and Node from the pins, in DIR.
ensure_tools() {
	local t="$1" f
	if [ ! -x "$t/llvm/bin/clang" ]; then
		log "LLVM $LLVM_VERSION"
		f="$(fetch "$LLVM_URL" "$LLVM_SHA256")"
		rm -rf "$t/llvm" && mkdir -p "$t/llvm"
		# Only the tools and clang's resource directory: the full tree is
		# about 9 GB, and no build here needs its libraries or headers.
		tar -xJf "$f" -C "$t/llvm" --strip-components=1 --wildcards '*/bin/*' '*/lib/clang/*'
	fi
	if [ ! -x "$t/zig/zig" ]; then
		log "Zig $ZIG_VERSION"
		f="$(fetch "$ZIG_URL" "$ZIG_SHA256")"
		rm -rf "$t/zig" && mkdir -p "$t/zig"
		tar -xJf "$f" -C "$t/zig" --strip-components=1
	fi
	if [ ! -x "$t/node/bin/node" ]; then
		log "Node $NODE_VERSION"
		f="$(fetch "$NODE_URL" "$NODE_SHA256")"
		rm -rf "$t/node" && mkdir -p "$t/node"
		tar -xJf "$f" -C "$t/node" --strip-components=1
	fi
}

# ensure_musl_sysroot DIR ARCH: the headers and libraries of musl for ARCH
# (amd64 or arm64) in DIR/sysroot-musl-ARCH, from musl-dev and the uapi
# headers of linux-libc-dev of the pinned Debian snapshot
# (kernels/toolchain.env), in the layout of the clang musl driver
# (usr/include, usr/lib). Prints the path. The stamp holds the sums.
ensure_musl_sysroot() {
	local t="$1" arch="$2" sr deb sum gnu sums
	case "$arch" in
	amd64) deb="$MUSL_DEV_AMD64_URL" sum="$MUSL_DEV_AMD64_SHA256" gnu=x86_64-linux-gnu ;;
	arm64) deb="$MUSL_DEV_ARM64_URL" sum="$MUSL_DEV_ARM64_SHA256" gnu=aarch64-linux-gnu ;;
	*) die "no musl sysroot for $arch" 64 ;;
	esac
	sr="$t/sysroot-musl-$arch"
	sums="$sum $SYSROOT_LINUX_LIBC_DEV_SHA256"
	if [ "$(cat "$sr/.podos-sums" 2>/dev/null)" != "$sums" ]; then
		log "musl sysroot $arch: ${deb##*/}, ${SYSROOT_LINUX_LIBC_DEV_URL##*/}" >&2
		rm -rf "$sr" "$sr.tmp" && mkdir -p "$sr.tmp/x" "$sr.tmp/usr/include" "$sr.tmp/usr/lib"
		dpkg-deb -x "$(fetch "$deb" "$sum")" "$sr.tmp/x" || die "cannot unpack ${deb##*/}"
		dpkg-deb -x "$(fetch "$SYSROOT_LINUX_LIBC_DEV_URL" "$SYSROOT_LINUX_LIBC_DEV_SHA256")" "$sr.tmp/x" ||
			die "cannot unpack ${SYSROOT_LINUX_LIBC_DEV_URL##*/}"
		cp -a "$sr.tmp/x/usr/include/${gnu%-gnu}-musl/." "$sr.tmp/usr/include/"
		cp -a "$sr.tmp/x/usr/lib/${gnu%-gnu}-musl/." "$sr.tmp/usr/lib/"
		# The uapi headers of Debian are relative symbolic links: copy their
		# targets.
		cp -rL "$sr.tmp/x/usr/include/linux" "$sr.tmp/x/usr/include/asm-generic" "$sr.tmp/usr/include/"
		cp -rL "$sr.tmp/x/usr/include/$gnu/asm" "$sr.tmp/usr/include/asm"
		rm -rf "$sr.tmp/x"
		printf '%s' "$sums" >"$sr.tmp/.podos-sums"
		mv "$sr.tmp" "$sr"
	fi
	printf '%s\n' "$sr"
}

# ensure_libclang DIR: libclang of the pinned LLVM release in DIR/llvm/lib,
# for bindgen (ensure_tools unpacks only bin/ and lib/clang/).
ensure_libclang() {
	local t="$1" f
	ls "$t"/llvm/lib/libclang.so* >/dev/null 2>&1 && return 0
	log "libclang of LLVM $LLVM_VERSION" >&2
	f="$(fetch "$LLVM_URL" "$LLVM_SHA256")"
	tar -xJf "$f" -C "$t/llvm" --strip-components=1 --wildcards '*/lib/libclang.so*'
}
