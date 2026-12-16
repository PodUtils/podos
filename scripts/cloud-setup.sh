#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Check one development profile. Never install host packages or launch watchers.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
. scripts/cloud-env.sh
usage() { echo "usage: scripts/cloud-setup.sh session|kernel|image|hypervisor [--offline] [--smoke]" >&2; exit 64; }
profile=${1:-}; [[ $# -gt 0 ]] || usage; shift
smoke=0
for arg; do
	case "$arg" in
	--offline) export PODOS_OFFLINE=1 ;;
	--smoke) smoke=1 ;;
	*) usage ;;
	esac
done
work=${PODOS_PROFILE_WORK:-$root/.work/profiles}
. "$root/kernels/lib.sh"
need() { local p; for p; do command -v "$p" >/dev/null || die "$profile: missing $p"; done; }
native() {
	case "$(uname -s):$(uname -m)" in
	Linux:x86_64) arch=amd64 ;;
	Linux:aarch64 | Linux:arm64) arch=arm64 ;;
	*) die "$profile: no pinned distribution tools for $(uname -s) $(uname -m)" ;;
	esac
}
if [[ ${PODOS_OFFLINE:-0} != 0 && ${PODOS_OFFLINE:-0} != 1 ]]; then die "PODOS_OFFLINE must be 0 or 1" 64; fi
case "$profile" in
session)
	need python3 git
	python3 -I -c 'import tomllib' || die "session: need Python 3.11 or later with tomllib"
	channel=$(python3 -I -c 'import tomllib; print(tomllib.load(open("rust-toolchain.toml","rb"))["toolchain"]["channel"])')
	export RUSTUP_AUTO_INSTALL=0
	tools=()
	if [[ -x "$work/rust/bin/rustup" ]]; then
		export CARGO_HOME="$work/rust" RUSTUP_HOME="$work/rustup"
		PATH="$CARGO_HOME/bin:$PATH"
	fi
	if ! command -v rustup >/dev/null && ! { command -v rustc && command -v cargo; } >/dev/null; then
		native
		# Install the pinned rustup in the checkout. Do not edit the user's profile.
		. "$root/images/pin.env"
		u=RUSTUP_URL_$arch s=RUSTUP_SHA256_$arch
		init=$(fetch "${!u}" "${!s}")
		export CARGO_HOME="$work/rust" RUSTUP_HOME="$work/rustup"
		mkdir -p "$CARGO_HOME/bin"
		install -m 755 "$init" "$work/rustup-init"
		# rustup-init is a static musl binary. Select the host ABI, not its own.
		local_abi=musl
		if getconf GNU_LIBC_VERSION >/dev/null 2>&1; then local_abi=gnu; fi
		case $arch in amd64) cpu=x86_64 ;; arm64) cpu=aarch64 ;; esac
		"$work/rustup-init" -y --no-modify-path --default-host "$cpu-unknown-linux-$local_abi" --default-toolchain none
		PATH="$CARGO_HOME/bin:$PATH"
	fi
	if command -v rustup >/dev/null; then
		if ! rustup which --toolchain "$channel" rustc >/dev/null 2>&1; then
			[[ ${PODOS_OFFLINE:-0} != 1 ]] || die "session: Rust $channel is not cached (offline)"
			rustup toolchain install "$channel" --profile minimal || die "session: failed to install Rust $channel"
		fi
		tools=(rustup run "$channel")
	fi
	for p in rustc cargo; do
		version=$("${tools[@]}" "$p" --version) || die "session: cannot execute $p"
		read -r name ver _ <<<"$version"
		[[ $name == "$p" && $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && ( $ver == "$channel" || $ver == "$channel".* ) ]] || die "session: expected $p $channel, got $version"
	done
	if [[ ${PODOS_OFFLINE:-0} == 1 ]]; then export CARGO_NET_OFFLINE=true; fi
	"${tools[@]}" cargo run -q --locked -p podos-todo -- check || die "session: locked TODO checker failed"
	;;
kernel)
	native
	[[ $arch == amd64 ]] || die "kernel: pinned unkernel host toolchain needs Linux x86_64"
	need git make flex bison bc m4 cmake ninja cpio autoconf automake pkg-config zstd tar xz
	pkg-config --exists openssl libelf liblz4 libzstd uuid zlib || die "kernel: missing host development libraries (see kernels.yml)"
	bash kernels/unkernel/build.sh toolchain
	if [[ $smoke == 1 ]]; then
		t="${PODOS_WORK:-$root/.work/unkernel}/tools"
		d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
		printf '%s\n' 'int main(void) { return 0; }' >"$d/test.c"
		timeout 60 "$t/llvm/bin/clang" -c "$d/test.c" -o "$d/test.o"
		timeout 60 "$t/zig/zig" cc -static "$d/test.c" -o "$d/test"
		timeout 5 "$d/test"
		timeout 5 "$t/node/bin/node" -e 'new WebAssembly.Module(Uint8Array.of(0,97,115,109,1,0,0,0))'
	fi
	;;
image)
	native
	need mmdebstrap mkfs.erofs fsck.erofs mke2fs debugfs zstd chroot unshare mount umount tar xz python3
	[[ -r /usr/share/keyrings/debian-archive-keyring.gpg ]] || die "image: missing Debian archive keyring"
	[[ $EUID == 0 ]] || die "image: complete image builds need root and private mount, UTS and network namespaces"
	[[ ${PODOS_MMDEBSTRAP_MODE:-root} == root || ${PODOS_MMDEBSTRAP_MODE:-root} == unshare ]] || die "image: unsupported mmdebstrap mode"
	unshare --mount --uts --net --propagation private true || die "image: creation of private mount, UTS or network namespaces denied"
	if [[ ${PODOS_MMDEBSTRAP_MODE:-root} == unshare ]]; then
		unshare --user --map-root-user true || die "image: user namespaces denied"
	fi
	PODOS_PROFILE_SMOKE="$smoke" bash images/build.sh agent-box-dev "$arch" profile
	if [[ $smoke == 1 ]]; then
		d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
		mkdir "$d/input"
		printf 'podos\n' >"$d/input/probe"
		timeout 20 mkfs.erofs -zlz4hc "$d/probe.erofs" "$d/input"
		timeout 20 fsck.erofs "$d/probe.erofs"
		timeout 20 mke2fs -q -F -t ext4 -d "$d/input" "$d/probe.ext4" 8M
		[[ $(debugfs -R 'cat /probe' "$d/probe.ext4" 2>/dev/null) == podos ]] || die "image: ext4 content differs"
		zstd -q "$d/probe.ext4"
		zstd -qt "$d/probe.ext4.zst"
	fi
	;;
hypervisor)
	native
	need docker python3 tar timeout
	need "${READELF:-readelf}"
	. "$root/hypervisors/qemu/pin.env"
	timeout 15 docker info >/dev/null || die "hypervisor: cannot reach Docker daemon"
	if ! timeout 15 docker image inspect "$IMAGE" >/dev/null 2>&1; then
		[[ ${PODOS_OFFLINE:-0} != 1 ]] || die "hypervisor: pinned build image is not cached (offline)"
		timeout 180 docker pull --platform "linux/$arch" "$IMAGE" || die "hypervisor: cannot fetch the pinned build image"
	fi
	alpine=${IMAGE#*:}; alpine=${alpine%@*}
	docker_args=(--pull=never --rm --network=none --read-only --cap-drop=ALL --platform "linux/$arch")
	[[ $smoke == 0 ]] || docker_args+=(-v "$root/hypervisors/qemu:/recipe:ro")
	timeout 20 docker run "${docker_args[@]}" "$IMAGE" sh -ec '
		test "$(uname -m)" = "$1"
		test "$(cat /etc/alpine-release)" = "$2"
		apk --version
		if [ "$3" = 1 ]; then sh -n /recipe/container.sh; test -r /recipe/pin.env; fi
	' sh "$(uname -m)" "$alpine" "$smoke" || die "hypervisor: cannot run the pinned native build container"
	;;
*) usage ;;
esac
echo "cloud-setup: $profile: passed"
