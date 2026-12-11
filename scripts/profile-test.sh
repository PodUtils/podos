#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Test failure propagation, offline mode and profile isolation without a host build.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" CARGO_HOME="$tmp/cargo" RUSTUP_HOME="$tmp/rustup"
export PODOS_PROFILE_WORK="$tmp/profile" PODOS_WORK="$tmp/work" PATH="$tmp/bin:$PATH"
mkdir -p "$HOME" "$tmp/bin" "$PODOS_WORK"
fail() { echo "profile-test: $*" >&2; exit 1; }
reject() {
	local want=$1; shift
	if "$@" >"$tmp/out" 2>&1; then fail "unexpected success: $*"; fi
	grep -Fq "$want" "$tmp/out" || { cat "$tmp/out" >&2; fail "missing diagnostic: $want"; }
}
setup() { bash scripts/cloud-setup.sh "$@"; }
channel=$(python3 -I -c 'import tomllib; print(tomllib.load(open("rust-toolchain.toml","rb"))["toolchain"]["channel"])')
export channel marker="$tmp/installed" trace="$tmp/trace"
cat >"$tmp/bin/rustup" <<'STUB'
#!/bin/sh
set -eu
case "$1" in
which) test "$2 $3 $4" = "--toolchain $channel rustc" && test -f "$marker" ;;
toolchain) test "$2 $3 $4 $5" = "install $channel --profile minimal"; echo install >>"$trace"; touch "$marker" ;;
run)
	test "$2" = "$channel" && test -f "$marker"
	case "$3:$4" in
	rustc:--version | cargo:--version) echo "$3 ${TEST_VER:-$channel.1} (fixture)" ;;
	cargo:run)
		shift 2; test "$*" = 'cargo run -q --locked -p podos-todo -- check'
		echo "record ${CARGO_NET_OFFLINE:-false}" >>"$trace"
		test "${TEST_RECORD:-1}" = 1 ;;
	*) exit 40 ;;
	esac ;;
*) exit 40 ;;
esac
STUB
chmod +x "$tmp/bin/rustup"
reject "not cached (offline)" setup session --offline
setup session
setup session --offline
[[ $(cat "$trace") == $'install\nrecord false\nrecord true' ]] || fail "wrong cold or cached execution"
export TEST_VER=0.0.0
reject "expected rustc" setup session
unset TEST_VER
export TEST_RECORD=0
reject "locked TODO checker failed" setup session --offline
unset TEST_RECORD

# Never accept an image compiler from the kernel pin or ambient PATH.
. "$root/images/pin.env"
case "$(uname -m)" in x86_64) arch=amd64 ;; aarch64 | arm64) arch=arm64 ;; *) exit 1 ;; esac
dir=$PODOS_WORK/$arch/profile-tools
mkdir -p "$dir"/{zig,node}/bin
stub() { printf '#!/bin/sh\nprintf "%%s\\n" "%s"\nexit %s\n' "$2" "${3:-0}" >"$1"; chmod +x "$1"; }
image_tools() { PODOS_OFFLINE=1 bash images/build.sh agent-box-dev "$arch" profile; }
stub "$dir/zig/bin/zig" "$ZIG_VERSION"; stub "$dir/node/bin/node" "v$NODE_VERSION"
image_tools
stub "$dir/zig/bin/zig" 0.0.0
reject "image: expected zig" image_tools
stub "$dir/zig/bin/zig" "$ZIG_VERSION"
stub "$dir/node/bin/node" "v$NODE_VERSION" 1
reject "image: cannot run node" image_tools
rm "$dir/node/bin/node"
reject "offline: missing cached" image_tools

# Image preflight must not accept a host that cannot run the root build.
for util in mmdebstrap mkfs.erofs fsck.erofs mke2fs debugfs zstd chroot unshare mount umount tar xz; do
	if ! command -v "$util" >/dev/null; then stub "$tmp/bin/$util" unused 1; fi
done
if [[ -r /usr/share/keyrings/debian-archive-keyring.gpg ]]; then
	if ((EUID)); then
		reject "need root" setup image --offline
	else
		stub "$tmp/bin/unshare" denied 1
		reject "creation of private" setup image --offline
		export PODOS_MMDEBSTRAP_MODE=invalid
		reject "unsupported mmdebstrap mode" setup image --offline
		unset PODOS_MMDEBSTRAP_MODE
	fi
fi
# The real CLI calls both Docker checks, verifies a cached digest and runs
# even a smoke probe without a pull or network. The fixture records argv.
cat >"$tmp/bin/docker" <<'STUB'
#!/bin/sh
echo "$*" >>"$trace"
case "$1" in
info) test "${TEST_ENGINE:-1}" = 1 ;;
image) test -f "$marker" ;;
pull) touch "$marker" ;;
run) test "${TEST_RUN:-1}" = 1 ;;
*) exit 40 ;;
esac
STUB
chmod +x "$tmp/bin/docker"
rm "$marker"; : >"$trace"
reject "not cached (offline)" setup hypervisor --offline
! grep -q '^pull' "$trace" || fail "offline pulled"
setup hypervisor --smoke
setup hypervisor --offline --smoke
[[ $(grep -c '^pull' "$trace") == 1 ]] || fail "unexpected image pulls"
grep -q '^run --pull=never --rm --network=none --read-only --cap-drop=ALL ' "$trace" || fail "unsafe container options"
export TEST_RUN=0; reject "cannot run the pinned native build container" setup hypervisor --smoke; unset TEST_RUN
export TEST_ENGINE=0; reject "cannot reach Docker daemon" setup hypervisor --offline; unset TEST_ENGINE
bash kernels/unkernel/toolchain-test.sh
echo "profile-test: passed"
