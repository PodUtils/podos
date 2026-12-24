#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build r64m (an x86-64 user-mode emulator for arm64 hosts) from source,
# static, for an arm64 Linux host.
#
#   hypervisors/r64m/build.sh arm64 [OUT]
#
# r64m runs only on arm64 hosts, so ARCH is arm64. The build runs on an
# x86_64 host (the pinned LLVM is an x86_64 build) as a cross build. Rust
# (R64M_RUST of pin.env, from rustup) compiles for
# aarch64-unknown-linux-musl with its own musl crt and libc.a; the crates
# have no C code; the pinned ld.lld links. Cargo.lock of the tag pins the
# crates (cargo fetch --locked, then an offline build).
# OUT (default .work/hypervisors/r64m/arm64) gets:
#   r64m-VERSION-linux-arm64.tar.gz  ./bin/r64m, ./share/licenses/r64m/LICENSE
#   r64m-VERSION.tar.xz              git archive of the tag
#   BUILDINFO.txt, SHA256SUMS
# BUILDINFO.txt has a line "build-flags: ..." (hypervisors/artifact.py).
# hypervisors/r64m/check.sh checks a build on an arm64 host.
# Exit codes: 0 built, 1 a step failed, 2 a pin is wrong, 64 usage.
set -euo pipefail

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 arm64 [OUT]" >&2; exit 64; }
arch=$1
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${PODOS_WORK:-$repo/.work/hypervisors}"
. "$repo/kernels/lib.sh"
. "$here/pin.env"
[ "$arch" = arm64 ] || die "r64m is for arm64 hosts only, not $arch" 64
triple=aarch64-unknown-linux-musl
[ "$(uname -m)" = x86_64 ] || die "build on an x86_64 host (the pinned LLVM is x86_64)" 64
out="${2:-$work/r64m/$arch}"
tools="$work/tools"
llvm="$tools/llvm"
src="$work/r64m/src"
target="$work/r64m/target"

source_tree() {
	if [ ! -d "$src/.git" ]; then
		log "fetch $R64M_REPO $R64M_TAG"
		rm -rf "$src.tmp" && mkdir -p "$src.tmp"
		git -C "$src.tmp" init -q
		git -C "$src.tmp" remote add origin "$R64M_REPO"
		git -C "$src.tmp" fetch -q --depth 1 origin "refs/tags/$R64M_TAG:refs/tags/$R64M_TAG"
		git -C "$src.tmp" -c advice.detachedHead=false checkout -q "refs/tags/$R64M_TAG"
		mv "$src.tmp" "$src"
	fi
	[ "$(git -C "$src" rev-parse HEAD)" = "$R64M_COMMIT" ] || die "$R64M_TAG of $R64M_REPO is not $R64M_COMMIT" 2
	[ -f "$src/Cargo.lock" ] || die "$R64M_TAG has no Cargo.lock" 2
	# r64m has no workspace of its own: an empty one keeps cargo from the
	# workspace of a checkout above the tree (podos itself under .work/).
	# The source asset is the git archive of the commit, not this tree.
	grep -q '^\[workspace\]' "$src/Cargo.toml" || printf '\n[workspace]\n' >>"$src/Cargo.toml"
}

ensure_tools "$tools"
source_tree
command -v rustup >/dev/null || die "no rustup"
rustup toolchain install --profile minimal "$R64M_RUST" >/dev/null
rustup target add --toolchain "$R64M_RUST" "$triple" >/dev/null

# Paths of this host stay out of the binary; rustc strips the symbols and
# the debug information that the release profile of r64m asks for.
cargo_home="${CARGO_HOME:-$HOME/.cargo}"
KEY="${triple//-/_}"
KEY="${KEY^^}"
export "CARGO_TARGET_${KEY}_LINKER=$llvm/bin/ld.lld"
export RUSTFLAGS="-C linker-flavor=ld.lld -C link-self-contained=yes -C strip=symbols --remap-path-prefix=$src=/build/r64m --remap-path-prefix=$cargo_home=/cargo"
SOURCE_DATE_EPOCH="$(git -C "$src" log -1 --format=%ct)"
export CARGO_INCREMENTAL=0 SOURCE_DATE_EPOCH
cargo_args=(--locked --offline --release --target "$triple" --bin r64m)
log "cargo fetch --locked ($R64M_TAG)"
(cd "$src" && cargo "+$R64M_RUST" fetch --locked --target "$triple")
log "cargo build $R64M_TAG for $triple"
(cd "$src" && cargo "+$R64M_RUST" build "${cargo_args[@]}" --target-dir "$target")

rm -rf "$out" && mkdir -p "$out/stage/bin" "$out/stage/share/licenses/r64m"
install -m 0755 "$target/$triple/release/r64m" "$out/stage/bin/r64m"
install -m 0644 "$src/LICENSE" "$out/stage/share/licenses/r64m/LICENSE"
READELF="$llvm/bin/llvm-readelf" "$repo/scripts/check-static.sh" "$out/stage/bin/r64m" >/dev/null || die "r64m is not static"
"$llvm/bin/llvm-readelf" -h "$out/stage/bin/r64m" | grep 'Machine:.*AArch64' >/dev/null || die "r64m is not an AArch64 program"
tar -C "$out/stage" --sort=name --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner -cf - . |
	gzip -n -9 >"$out/r64m-$R64M_VERSION-linux-$arch.tar.gz"
rm -rf "$out/stage"
git -C "$src" archive --prefix="r64m-$R64M_VERSION/" "$R64M_COMMIT" | xz -T1 -9 >"$out/r64m-$R64M_VERSION.tar.xz"
# The flags with the paths of this host as names: SRC the source tree,
# CARGO_HOME, LLVM the pinned LLVM.
flags="cargo +$R64M_RUST build ${cargo_args[*]}; CARGO_TARGET_${KEY}_LINKER=LLVM/bin/ld.lld"
flags="$flags; RUSTFLAGS=${RUSTFLAGS//$src/SRC}"
flags="${flags//$cargo_home/CARGO_HOME}; SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH"
{
	echo "r64m $R64M_TAG commit $R64M_COMMIT for $triple"
	echo "build-flags: $flags"
	(cd "$here" && sha256sum pin.env build.sh)
	echo "Cargo.lock $(sha256sum <"$src/Cargo.lock" | cut -d' ' -f1)"
	rustc "+$R64M_RUST" --version
	"$llvm/bin/ld.lld" --version | sed -n 1p
} >"$out/BUILDINFO.txt"
(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
log "artifacts in $out"
cat "$out/SHA256SUMS"
