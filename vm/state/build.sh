#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build vm-state (crates/vm-state), static, for a host of a VM (vm/STATE.md).
#
#   vm/state/build.sh amd64|arm64 [OUT]
#
# Rust brings musl and the linker, and no part of the program is C, so arm64
# is a cross build with no other tool. The toolchain is that of
# rust-toolchain.toml, the crates those of Cargo.lock. OUT (default
# .work/vm/state/ARCH) gets vm-state-linux-ARCH and SHA256SUMS.
# Exit codes: 0 built, 1 a step failed, 64 usage.
set -euo pipefail
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 amd64|arm64 [OUT]" >&2; exit 64; }
arch=$1
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
case $arch in
amd64) triple=x86_64-unknown-linux-musl ;;
arm64) triple=aarch64-unknown-linux-musl ;;
*) echo "$0: unknown arch $arch" >&2; exit 64 ;;
esac
out="${2:-${PODOS_WORK:-$repo/.work/vm}/state/$arch}"
cd "$repo"
rustup target add "$triple" >/dev/null 2>&1 || { echo "vm-state: no Rust for $triple" >&2; exit 1; }
# Fixed names for the paths of this host, and no build id.
cargo_home="${CARGO_HOME:-$HOME/.cargo}"
sysroot=$(rustc --print sysroot)
export RUSTFLAGS="-C linker=rust-lld -C target-feature=+crt-static -C strip=symbols --remap-path-prefix=$repo=/podos --remap-path-prefix=$cargo_home=/cargo --remap-path-prefix=$sysroot=/rust"
CARGO_INCREMENTAL=0 cargo build -q --release --locked -p vm-state --target "$triple"
rm -rf "${out:?}" && mkdir -p "$out"
cp "${CARGO_TARGET_DIR:-$repo/target}/$triple/release/vm-state" "$out/vm-state-linux-$arch"
READELF="${READELF:-readelf}" scripts/check-static.sh "$out/vm-state-linux-$arch"
(cd "$out" && sha256sum "vm-state-linux-$arch" | tee SHA256SUMS)
