#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build Cloud Hypervisor from source, static, for one host architecture.
#
#   hypervisors/cloud-hypervisor/build.sh ARCH [OUT]
#
# ARCH is amd64 or arm64. The build runs on an x86_64 host (the pinned LLVM
# is an x86_64 build); arm64 is a cross build. Rust (CH_RUST of pin.env,
# from rustup) compiles for ARCH-unknown-linux-musl with its own musl crt
# and libc.a; the C code of the crates (ring) compiles with the pinned
# clang against musl-dev of the pinned Debian snapshot; the pinned ld.lld
# links. OUT (default .work/hypervisors/cloud-hypervisor/ARCH) gets:
#   cloud-hypervisor-VERSION-linux-ARCH.tar.gz  ./bin/cloud-hypervisor and
#                                               ./bin/ch-remote
#   cloud-hypervisor-VERSION.tar.xz             git archive of the tag
#   BUILDINFO.txt, SHA256SUMS
# hypervisors/cloud-hypervisor/check.sh checks a build on its host.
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
amd64) triple=x86_64-unknown-linux-musl ctriple=x86_64-linux-musl deb_url=$MUSL_DEV_AMD64_URL deb_sum=$MUSL_DEV_AMD64_SHA256 ;;
arm64) triple=aarch64-unknown-linux-musl ctriple=aarch64-linux-musl deb_url=$MUSL_DEV_ARM64_URL deb_sum=$MUSL_DEV_ARM64_SHA256 ;;
*) die "unknown arch $arch" 64 ;;
esac
[ "$(uname -m)" = x86_64 ] || die "build on an x86_64 host (the pinned LLVM is x86_64)" 64
out="${2:-$work/cloud-hypervisor/$arch}"
tools="$work/tools"
llvm="$tools/llvm"
sr="$tools/sysroot-musl-$arch"
src="$work/cloud-hypervisor/src"
target="$work/cloud-hypervisor/target"

# The musl headers and libraries of ARCH for the C code of the crates.
musl_sysroot() {
	[ "$(cat "$sr/.podos-sum" 2>/dev/null)" = "$deb_sum" ] && return 0
	log "musl sysroot $arch: ${deb_url##*/}"
	rm -rf "$sr" "$sr.tmp" && mkdir -p "$sr.tmp/x" "$sr.tmp/usr"
	dpkg-deb -x "$(fetch "$deb_url" "$deb_sum")" "$sr.tmp/x" || die "cannot unpack ${deb_url##*/}"
	cp -a "$sr.tmp/x/usr/include/$ctriple" "$sr.tmp/usr/include"
	cp -a "$sr.tmp/x/usr/lib/$ctriple" "$sr.tmp/usr/lib"
	rm -rf "$sr.tmp/x"
	printf '%s' "$deb_sum" >"$sr.tmp/.podos-sum"
	mv "$sr.tmp" "$sr"
}

source_tree() {
	if [ ! -d "$src/.git" ]; then
		log "fetch $CH_REPO $CH_TAG"
		rm -rf "$src.tmp" && mkdir -p "$src.tmp"
		git -C "$src.tmp" init -q
		git -C "$src.tmp" remote add origin "$CH_REPO"
		git -C "$src.tmp" fetch -q --depth 1 origin "refs/tags/$CH_TAG:refs/tags/$CH_TAG"
		git -C "$src.tmp" -c advice.detachedHead=false checkout -q "refs/tags/$CH_TAG"
		mv "$src.tmp" "$src"
	fi
	[ "$(git -C "$src" rev-parse HEAD)" = "$CH_COMMIT" ] || die "$CH_TAG of $CH_REPO is not $CH_COMMIT" 2
}

ensure_tools "$tools"
musl_sysroot
source_tree
command -v rustup >/dev/null || die "no rustup"
rustup toolchain install --profile minimal "$CH_RUST" >/dev/null
rustup target add --toolchain "$CH_RUST" "$triple" >/dev/null

# Paths of this host stay out of the binary; rustc strips the symbols.
cargo_home="${CARGO_HOME:-$HOME/.cargo}"
key="${triple//-/_}"
KEY="${key^^}"
export "CC_$key=$llvm/bin/clang --target=$ctriple --sysroot=$sr"
export "AR_$key=$llvm/bin/llvm-ar"
export "CFLAGS_$key=-ffile-prefix-map=$cargo_home=/cargo -ffile-prefix-map=$src=/build/cloud-hypervisor"
export "CARGO_TARGET_${KEY}_LINKER=$llvm/bin/ld.lld"
export RUSTFLAGS="-C linker-flavor=ld.lld -C link-self-contained=yes -C strip=symbols --remap-path-prefix=$src=/build/cloud-hypervisor --remap-path-prefix=$cargo_home=/cargo"
SOURCE_DATE_EPOCH="$(git -C "$src" log -1 --format=%ct)"
export CARGO_INCREMENTAL=0 SOURCE_DATE_EPOCH
log "cargo build $CH_TAG for $triple (features $CH_FEATURES)"
(cd "$src" && cargo "+$CH_RUST" build --locked --release --target "$triple" --features "$CH_FEATURES" \
	--target-dir "$target" --bin cloud-hypervisor --bin ch-remote)

rm -rf "$out" && mkdir -p "$out/stage/bin"
for b in cloud-hypervisor ch-remote; do
	install -m 0755 "$target/$triple/release/$b" "$out/stage/bin/$b"
	READELF="$llvm/bin/llvm-readelf" "$repo/scripts/check-static.sh" "$out/stage/bin/$b" >/dev/null || die "$b is not static"
done
tar -C "$out/stage" --sort=name --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner -cf - . |
	gzip -n -9 >"$out/cloud-hypervisor-$CH_VERSION-linux-$arch.tar.gz"
rm -rf "$out/stage"
git -C "$src" archive --prefix="cloud-hypervisor-$CH_VERSION/" "$CH_COMMIT" | xz -T1 -9 >"$out/cloud-hypervisor-$CH_VERSION.tar.xz"
{
	echo "cloud-hypervisor $CH_TAG commit $CH_COMMIT for $triple, features $CH_FEATURES"
	(cd "$here" && sha256sum pin.env build.sh)
	"rustc" "+$CH_RUST" --version
	"$llvm/bin/clang" --version | head -1
	echo "musl-dev ${deb_url##*/} sha256 $deb_sum"
} >"$out/BUILDINFO.txt"
(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
log "artifacts in $out"
cat "$out/SHA256SUMS"
