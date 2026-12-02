#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build the unkernel bundle of podos: unkernel.wasm (Linux 7.3 on wasm64
# with the kwemu aarch64 CPU) and the arm64 distro images, from the pinned
# upstream commit (pin.env) plus the podos patch series (patches/).
#
#   kernels/unkernel/build.sh [all|toolchain|source|kernel|dist]  (default: all)
#
# Steps:
#   toolchain  fetch clang (LLVM release), Zig and Node; check SHA-256
#   source     clone upstream at UNKERNEL_COMMIT; apply patches/unkernel
#              (git am) and add patches/linux to upstream's kernel series
#   kernel     upstream kernel/build.sh all, with fragments/podos.config
#   dist       copy the artifacts to $OUT and write SHA256SUMS
#
# Variables:
#   PODOS_WORK  work directory (default: .work/unkernel in the repository)
#   PODOS_DL    download cache (default: $PODOS_WORK/dl)
#   OUT         artifact directory (default: $PODOS_WORK/out)
#   JOBS        parallelism (default: nproc)
#
# Exit codes: 0 done, 1 a step failed, 2 a pin or a checksum is wrong,
# 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
. "$here/pin.env"
work="${PODOS_WORK:-$repo/.work/unkernel}"
dl="${PODOS_DL:-$work/dl}"
out="${OUT:-$work/out}"
tools="$work/tools"
src="$work/src"
export JOBS="${JOBS:-$(nproc)}"

log() { printf '=== [%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die() { echo "unkernel: $*" >&2; exit "${2:-1}"; }

# fetch URL SHA256: download into $dl once, then check the sum each time.
fetch() {
	local url="$1" sum="$2" f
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

step_toolchain() {
	local f
	if [ ! -x "$tools/llvm/bin/clang" ]; then
		log "LLVM $LLVM_VERSION"
		f="$(fetch "$LLVM_URL" "$LLVM_SHA256")"
		rm -rf "$tools/llvm" && mkdir -p "$tools/llvm"
		# Only the tools and clang's resource directory: the full tree is
		# about 9 GB and the build needs neither its libraries nor headers.
		tar -xJf "$f" -C "$tools/llvm" --strip-components=1 --wildcards '*/bin/*' '*/lib/clang/*'
	fi
	if [ ! -x "$tools/zig/zig" ]; then
		log "Zig $ZIG_VERSION"
		f="$(fetch "$ZIG_URL" "$ZIG_SHA256")"
		rm -rf "$tools/zig" && mkdir -p "$tools/zig"
		tar -xJf "$f" -C "$tools/zig" --strip-components=1
	fi
	if [ ! -x "$tools/node/bin/node" ]; then
		log "Node $NODE_VERSION"
		f="$(fetch "$NODE_URL" "$NODE_SHA256")"
		rm -rf "$tools/node" && mkdir -p "$tools/node"
		tar -xJf "$f" -C "$tools/node" --strip-components=1
	fi
}

use_toolchain() {
	export PATH="$tools/llvm/bin:$tools/zig:$tools/node/bin:$PATH"
	export ZIG="$tools/zig/zig"
}

git_podos() {
	git -C "$src" -c user.name=podos -c user.email=podos@localhost \
		-c commit.gpgsign=false "$@"
}

step_source() {
	local p n
	if [ ! -d "$src/.git" ]; then
		log "clone $UNKERNEL_REPO at $UNKERNEL_COMMIT"
		rm -rf "$src.tmp" && mkdir -p "$src.tmp"
		git -C "$src.tmp" init -q
		git -C "$src.tmp" remote add origin "$UNKERNEL_REPO"
		git -C "$src.tmp" fetch -q --depth 1 origin "$UNKERNEL_COMMIT"
		git -C "$src.tmp" checkout -q --detach FETCH_HEAD
		mv "$src.tmp" "$src"
	fi
	if ! git -C "$src" rev-parse -q --verify podos >/dev/null; then
		[ "$(git -C "$src" rev-parse HEAD)" = "$UNKERNEL_COMMIT" ] ||
			die "$src is not at $UNKERNEL_COMMIT" 2
		git_podos checkout -q -b podos
		for p in "$here"/patches/unkernel/*.patch; do
			[ -e "$p" ] || continue
			git_podos am -q --committer-date-is-author-date "$p" || die "patch does not apply: $p"
		done
		# The Linux patches join upstream's series, so upstream's own
		# kernel/build.sh applies them on its kernel tree (branch
		# kw-arm64-user) after its own patches.
		for p in "$here"/patches/linux/*.patch; do
			[ -e "$p" ] || continue
			n="podos-${p##*/}"
			cp "$p" "$src/kernel/patches/linux/$n"
			printf '%s\n' "$n" >>"$src/kernel/patches/linux/series"
		done
		git_podos add kernel/patches/linux
		git_podos commit -q -m "podos: add the podos Linux patches to the series" || true
	fi
	log "source: $(git -C "$src" rev-parse --short HEAD) on $UNKERNEL_COMMIT"
}

step_kernel() {
	use_toolchain
	cd "$src"
	./setup.sh --check
	export KW_EXTRA_FRAGS="$here/fragments/podos.config" KW_RELEASE=1 KW_SMP=1
	log "kernel/build.sh all (JOBS=$JOBS)"
	kernel/build.sh all
}

step_dist() {
	local b="$src/vendor/build" f
	rm -rf "$out" && mkdir -p "$out"
	cp "$b/bundle/unkernel.wasm" "$out/"
	for f in "$b"/distro/*.erofs "$b"/distro/*.id "$b"/distro/distros.json; do
		[ -e "$f" ] && cp "$f" "$out/"
	done
	[ -f "$out/alpine.erofs" ] && [ -f "$out/debian.erofs" ] ||
		die "the distro images are missing in $b/distro"
	cp "$b/kernel/.config" "$out/config-up"
	cp "$b/kernel-smp/.config" "$out/config-smp"
	{
		echo "unkernel $UNKERNEL_COMMIT"
		echo "podos patches:"
		(cd "$here" && sha256sum patches/unkernel/*.patch patches/linux/*.patch fragments/*.config)
		clang --version | head -1
		zig version
		node --version
	} >"$out/BUILDINFO.txt" 2>/dev/null
	(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
	log "artifacts in $out"
	cat "$out/SHA256SUMS"
}

case "${1:-all}" in
all) step_toolchain; step_source; step_kernel; step_dist ;;
toolchain) step_toolchain ;;
source) step_source ;;
kernel) step_kernel ;;
dist) use_toolchain; step_dist ;;
*) echo "usage: $0 [all|toolchain|source|kernel|dist]" >&2; exit 64 ;;
esac
