#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build the unkernel bundle of podos: unkernel.wasm (Linux 7.3 on wasm64
# with the kwemu aarch64 CPU) and the arm64 distro images, from the pinned
# upstream commit (pin.env) plus the podos patch series (patches/).
#
#   kernels/unkernel/build.sh [all|toolchain|source|kernel|smoke|dist]  (default: all)
#
# Steps:
#   toolchain  fetch clang (LLVM release), Zig and Node (kernels/toolchain.env)
#   source     clone upstream at UNKERNEL_COMMIT; apply patches/unkernel
#              (git am) and add patches/linux to upstream's kernel series
#   kernel     upstream kernel/build.sh all, with fragments/podos.config
#   smoke      boot the bundle with the Debian image under Node and check the
#              release, kwemu top-byte-ignore and the 9p lag (smoke/smoke.sh)
#   dist       copy the artifacts to $OUT and write SHA256SUMS
#
# Variables:
#   PODOS_WORK  work directory (default: .work/unkernel in the repository)
#   PODOS_DL    download cache (default: $PODOS_WORK/dl)
#   OUT         artifact directory (default: $PODOS_WORK/out)
#   JOBS        parallelism (default: nproc)
#
# Exit codes: 0 done, 1 a step or the smoke test failed, 2 a pin or a
# checksum is wrong, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${PODOS_WORK:-$repo/.work/unkernel}"
. "$here/../lib.sh"
. "$here/pin.env"
out="${OUT:-$work/out}"
tools="$work/tools"
src="$work/src"
export JOBS="${JOBS:-$(nproc)}"

step_toolchain() { ensure_tools "$tools"; }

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

step_smoke() {
	use_toolchain
	local b="$src/vendor/build"
	"$here/smoke/smoke.sh" "$src" "$b/bundle/unkernel.wasm" "$b/distro/debian.erofs" \
		"$tools/zig/zig" "$work" | tee "$work/smoke.txt"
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
	[ -f "$work/smoke.txt" ] && cp "$work/smoke.txt" "$out/smoke.txt"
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
all) step_toolchain; step_source; step_kernel; step_smoke; step_dist ;;
toolchain) step_toolchain ;;
source) step_source ;;
kernel) step_kernel ;;
smoke) step_smoke ;;
dist) use_toolchain; step_dist ;;
*) echo "usage: $0 [all|toolchain|source|kernel|smoke|dist]" >&2; exit 64 ;;
esac
