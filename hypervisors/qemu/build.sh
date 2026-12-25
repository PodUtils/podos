#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build the static QEMU of podos for one host in its pinned container, then
# check the assets on this host.
#
#   hypervisors/qemu/build.sh ARCH [OUT]
#
# ARCH is amd64 or arm64 and must be the architecture of this host (the
# container runs natively). OUT (default .work/qemu/ARCH) gets dist/ (the
# assets of this host) and source/ (the source assets). PODOS_QEMU_RELEASE
# (default the version of pin.env) names a rebuild: VERSION.N.
# PODOS_QEMU_VARIANT=NAME builds the variant of variants/NAME.env (pcache,
# pcid): its targets and patches; its archives are named qemu-NAME-REST in
# place of qemu-REST (qemu-pcache-riscv64-..., qemu-pcid-system-x86_64-...),
# so that a release holds them beside QEMU.
# Needs docker, python3, and readelf or llvm-readelf for the check.
# Exit codes: 0 built and checked, 1 the build or a check failed, 64 usage.
set -euo pipefail
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 amd64|arm64 [OUT]" >&2; exit 64; }
arch=$1
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work="${PODOS_WORK:-$root/.work/hypervisors}"
. "$root/kernels/lib.sh"
. "$here/pin.env"
variant=${PODOS_QEMU_VARIANT:-}
if [ -n "$variant" ]; then
	[ -f "$here/variants/$variant.env" ] || { echo "build.sh: no variant $variant" >&2; exit 64; }
	. "$here/variants/$variant.env"
	case ",$VARIANT_HOSTS," in
	*",$arch,"*) ;;
	*) echo "build.sh: the variant $variant is for $VARIANT_HOSTS, not $arch" >&2; exit 64 ;;
	esac
fi
case $arch in
amd64) uname_m=x86_64 platform=linux/amd64 ;;
arm64) uname_m=aarch64,arm64 platform=linux/arm64 ;;
*) echo "build.sh: unknown arch $arch" >&2; exit 64 ;;
esac
case ",$uname_m," in
*",$(uname -m),"*) ;;
*) echo "build.sh: this host is $(uname -m), not $arch: build on a native host" >&2; exit 64 ;;
esac
release=${PODOS_QEMU_RELEASE:-$PKG_VERSION}
case $release in
"$PKG_VERSION" | "$PKG_VERSION".[1-9]*) ;;
*) echo "build.sh: release $release is not $PKG_VERSION or $PKG_VERSION.N" >&2; exit 64 ;;
esac
out=${2:-$root/.work/qemu/$arch}
mkdir -p "$out"
out=$(cd "$out" && pwd)
[ -z "$(find "$out" -mindepth 1 -maxdepth 1)" ] || { echo "build.sh: $out is not empty" >&2; exit 1; }

env=$out/.env
{
	grep -E '^[A-Z0-9_]+=' "$here/pin.env" | grep -Ev '^(PKG_NAME|PKG_TARGETS)='
	echo "PKG_NAME=$PKG_NAME"
	echo "PKG_TARGETS=$PKG_TARGETS"
	echo "PKG_RELEASE=$release"
	echo "PKG_ARCH=$arch"
	echo "PKG_UNAME_M=$uname_m"
	echo "PKG_OUT_OWNER=$(id -u):$(id -g)"
	[ -z "${PKG_PATCHES:-}" ] || echo "PKG_PATCHES=$PKG_PATCHES"
} >"$env"
# Each source, before the build: from its own server, or from the copy of podos.
src="$work/qemu-sources"
rm -rf "$src" && mkdir -p "$src/git"
source_file() { cp "$(fetch "$1" "$2")" "$src/${1##*/}"; }
source_git() { fetch_commit "$src/git/$2" "$1" "$2" "refs/tags/$3"; }
source_file "$PKG_SOURCE_TARBALL" "$PKG_SOURCE_TARBALL_SHA256"
source_file "$PKG_SOURCE_SIGNATURE" "$PKG_SOURCE_SIGNATURE_SHA256"
source_file "$DEP_GLIB_TARBALL" "$DEP_GLIB_TARBALL_SHA256"
source_git "$PKG_SOURCE_REPO" "$PKG_SOURCE_COMMIT" "$PKG_SOURCE_REF"
source_git "$DEP_LIBSLIRP_REPO" "$DEP_LIBSLIRP_COMMIT" "$DEP_LIBSLIRP_REF"
source_git "$DEP_LIBAIO_REPO" "$DEP_LIBAIO_COMMIT" "$DEP_LIBAIO_REF"
source_git "$DEP_LIBFUSE_REPO" "$DEP_LIBFUSE_COMMIT" "$DEP_LIBFUSE_REF"
echo "build.sh: $PKG_NAME $release for $platform in $IMAGE"
docker run --rm --platform "$platform" --env-file "$env" -v "$here:/recipe:ro" -v "$src:/sources:ro" -v "$out:/out" \
	"$IMAGE" /bin/sh /recipe/container.sh
rm -f "$env"
PKG_NAME=$PKG_NAME PKG_TARGETS=$PKG_TARGETS sh "$here/check.sh" "$out/dist" "$release" "$arch"
[ -z "$variant" ] || sh "$here/variants/check-$variant.sh" "$out/dist" "$release" "$arch"
if [ -n "$variant" ]; then
	for f in "$out"/dist/qemu-*-"$release"-linux-"$arch".tar.gz; do
		b=${f##*/}
		mv "$f" "$out/dist/qemu-$variant-${b#qemu-}"
	done
fi
