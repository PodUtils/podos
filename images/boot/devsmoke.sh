#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The smoke test of the dev layer (image agent-box-dev). images/build.sh
# (step smoke) runs it as the user agent in a chroot of the image with no
# network: each tool prints its version, the pinned programs are static,
# and a test crate builds to a static program with cargo, zig cc and
# cargo zigbuild for the musl target of the architecture, from the
# toolchain that its rust-toolchain.toml names.
#
#   devsmoke.sh MUSL_TARGET RUST_VERSION
#
# Exit codes: 0 done, 1 a tool failed, 64 usage.
set -eu

[ $# -eq 2 ] || { echo "usage: $0 MUSL_TARGET RUST_VERSION" >&2; exit 64; }
target="$1" ver="$2"
fail() { echo "devsmoke: $*" >&2; exit 1; }

# static FILE...: no program interpreter and no needed library.
static() {
	for f in "$@"; do
		[ -f "$f" ] || fail "$f: no such file"
		if readelf -lW "$f" | grep -q 'Requesting program interpreter' ||
			readelf -dW "$f" 2>/dev/null | grep -q '(NEEDED)'; then
			fail "$f: not static"
		fi
	done
	echo "static: $*"
}

rustup --version 2>/dev/null
rustc --version
cargo --version
cargo clippy --version
cargo fmt --version
# A shell with no profile finds the rustup home by ~/.rustup.
env -u RUSTUP_HOME rustc --version >/dev/null || fail "rustup needs RUSTUP_HOME"
echo "zig $(zig version)"
cargo-zigbuild --version
cargo-deny --version
echo "actionlint $(actionlint --version | head -n 1)"
shellcheck --version | sed -n 2p
echo "node $(node --version)"
groff --version | head -n 1
printf '.Dd\n.Dt T 1\n.Os\n.Sh NAME\n.Nm t\n.Nd t\n' | mandoc -T utf8 >/dev/null && echo "mandoc: renders"
dash -c 'echo "dash: runs"'
busybox | head -n 1
cpio --version | head -n 1
clang --version | head -n 1
ld.lld --version
command -v musl-gcc
openssl version
tmux -V
qemu-img --version | head -n 1
python3 -c 'import sys, yaml; print("python", sys.version.split()[0], "yaml", yaml.__version__)'
systemctl --version | head -n 1
static /usr/local/bin/rustup /usr/local/bin/zig /usr/local/bin/cargo-zigbuild /usr/local/bin/cargo-deny \
	/usr/local/bin/actionlint /usr/local/bin/shellcheck /usr/local/bin/node

d=$(mktemp -d)
cd "$d"
cargo new -q --vcs none hello
cd hello
printf '[toolchain]\nchannel = "%s"\ncomponents = ["clippy", "rustfmt"]\ntargets = ["x86_64-unknown-linux-musl", "aarch64-unknown-linux-musl"]\n' \
	"$ver" >rust-toolchain.toml
cargo build -q --release --target "$target"
static "target/$target/release/hello"
"target/$target/release/hello"
cargo clippy -q --target "$target" -- -D warnings
cargo fmt --check
CARGO_TARGET_DIR=zt cargo zigbuild -q --release --target "$target"
static "zt/$target/release/hello"
printf 'int main(void) { return 0; }\n' >c.c
zig cc -target "${target%%-*}-linux-musl" -static -o c c.c
static c
./c
cd /
rm -rf "$d"
echo "devsmoke: pass ($target)"
