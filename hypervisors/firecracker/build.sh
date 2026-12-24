#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build Firecracker from source, static, for one host architecture.
#
#   hypervisors/firecracker/build.sh ARCH [OUT]
#
# ARCH is amd64 or arm64. The build runs on an x86_64 host (the pinned LLVM
# is an x86_64 build); arm64 is a cross build. Rust (FC_RUST of pin.env,
# from rustup) compiles for ARCH-unknown-linux-musl with its own musl crt
# and libc.a; the C code of the crates (aws-lc-sys, userfaultfd-sys)
# compiles with the pinned clang against musl-dev and the uapi headers of
# the pinned Debian snapshot; bindgen loads the libclang of the pinned LLVM
# with the same sysroot; the pinned ld.lld links. OUT (default .work/hypervisors/firecracker/ARCH) gets:
#   firecracker-VERSION-linux-ARCH.tar.gz  ./bin/firecracker, ./bin/jailer
#   firecracker-VERSION.tar.xz             git archive of the tag
#   BUILDINFO.txt, SHA256SUMS
# hypervisors/firecracker/check.sh checks a build on its host.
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
amd64) triple=x86_64-unknown-linux-musl ctriple=x86_64-linux-musl ;;
arm64) triple=aarch64-unknown-linux-musl ctriple=aarch64-linux-musl ;;
*) die "unknown arch $arch" 64 ;;
esac
[ "$(uname -m)" = x86_64 ] || die "build on an x86_64 host (the pinned LLVM is x86_64)" 64
out="${2:-$work/firecracker/$arch}"
tools="$work/tools"
llvm="$tools/llvm"
src="$work/firecracker/src"
target="$work/firecracker/target"

source_tree() {
	if [ ! -d "$src/.git" ]; then
		log "fetch $FC_REPO $FC_TAG"
		rm -rf "$src.tmp" && mkdir -p "$src.tmp"
		git -C "$src.tmp" init -q
		git -C "$src.tmp" remote add origin "$FC_REPO"
		git -C "$src.tmp" fetch -q --depth 1 origin "refs/tags/$FC_TAG:refs/tags/$FC_TAG"
		git -C "$src.tmp" -c advice.detachedHead=false checkout -q "refs/tags/$FC_TAG"
		mv "$src.tmp" "$src"
	fi
	[ "$(git -C "$src" rev-parse HEAD)" = "$FC_COMMIT" ] || die "$FC_TAG of $FC_REPO is not $FC_COMMIT" 2
}

ensure_tools "$tools"
ensure_libclang "$tools"
# The static libseccomp of the build host for the build script (only
# libseccomp.a in the directory, so the link takes no shared library).
hostlib="$tools/host-libseccomp"
if [ "$(cat "$hostlib/.podos-sum" 2>/dev/null)" != "$FC_HOST_LIBSECCOMP_SHA256" ]; then
	rm -rf "$hostlib" "$hostlib.tmp" && mkdir -p "$hostlib.tmp/x"
	dpkg-deb -x "$(fetch "$FC_HOST_LIBSECCOMP_URL" "$FC_HOST_LIBSECCOMP_SHA256")" "$hostlib.tmp/x"
	cp "$hostlib.tmp/x/usr/lib/x86_64-linux-gnu/libseccomp.a" "$hostlib.tmp/"
	rm -rf "$hostlib.tmp/x"
	printf '%s' "$FC_HOST_LIBSECCOMP_SHA256" >"$hostlib.tmp/.podos-sum"
	mv "$hostlib.tmp" "$hostlib"
fi
export LIBRARY_PATH="$hostlib${LIBRARY_PATH:+:$LIBRARY_PATH}"
sr="$(ensure_musl_sysroot "$tools" "$arch")"
source_tree
command -v rustup >/dev/null || die "no rustup"
rustup toolchain install --profile minimal "$FC_RUST" >/dev/null
rustup target add --toolchain "$FC_RUST" "$triple" >/dev/null

# Paths of this host stay out of the binary; rustc strips the symbols.
cargo_home="${CARGO_HOME:-$HOME/.cargo}"
key="${triple//-/_}"
KEY="${key^^}"
export "CC_$key=$llvm/bin/clang --target=$ctriple --sysroot=$sr"
export "CXX_$key=$llvm/bin/clang++ --target=$ctriple --sysroot=$sr"
export "AR_$key=$llvm/bin/llvm-ar"
# bindgen (userfaultfd-sys): the libclang of the pinned LLVM, and the headers
# of the target sysroot, not those of this host.
export LIBCLANG_PATH="$llvm/lib" "BINDGEN_EXTRA_CLANG_ARGS_$key=--target=$ctriple --sysroot=$sr"
export "CFLAGS_$key=-ffile-prefix-map=$cargo_home=/cargo -ffile-prefix-map=$src=/build/firecracker"
export "CARGO_TARGET_${KEY}_LINKER=$llvm/bin/ld.lld"
# RUSTFLAGS replaces the rustflags of .cargo/config.toml: keep its
# codegen-units=1.
export RUSTFLAGS="-Ccodegen-units=1 -C linker-flavor=ld.lld -C link-self-contained=yes -C strip=symbols --remap-path-prefix=$src=/build/firecracker --remap-path-prefix=$cargo_home=/cargo"
SOURCE_DATE_EPOCH="$(git -C "$src" log -1 --format=%ct)"
export CARGO_INCREMENTAL=0 SOURCE_DATE_EPOCH
log "cargo build $FC_TAG for $triple"
(cd "$src" && cargo "+$FC_RUST" build --locked --release --target "$triple" --target-dir "$target" \
	-p firecracker -p jailer --bins)

rm -rf "$out" && mkdir -p "$out/stage/bin"
for b in firecracker jailer; do
	install -m 0755 "$target/$triple/release/$b" "$out/stage/bin/$b"
	READELF="$llvm/bin/llvm-readelf" "$repo/scripts/check-static.sh" "$out/stage/bin/$b" >/dev/null || die "$b is not static"
done
tar -C "$out/stage" --sort=name --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner -cf - . |
	gzip -n -9 >"$out/firecracker-$FC_VERSION-linux-$arch.tar.gz"
rm -rf "$out/stage"
git -C "$src" archive --prefix="firecracker-$FC_VERSION/" "$FC_COMMIT" | xz -T1 -9 >"$out/firecracker-$FC_VERSION.tar.xz"
{
	echo "firecracker $FC_TAG commit $FC_COMMIT for $triple"
	(cd "$here" && sha256sum pin.env build.sh)
	"rustc" "+$FC_RUST" --version
	"$llvm/bin/clang" --version | sed -n 1p
	cat "$sr/.podos-sums"; echo " (musl-dev, linux-libc-dev)"
} >"$out/BUILDINFO.txt"
(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
log "artifacts in $out"
cat "$out/SHA256SUMS"
