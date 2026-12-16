#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build passt, static, with the patches of vm/passt/patches: the network of
# a VM that is an ordinary process (vm/README.md). It turns the frames of
# the guest into sockets of the host, and needs no privilege, no tap and,
# with --no-namespaces, no namespace.
#
#   vm/passt/build.sh ARCH [OUT]
#
# ARCH is amd64 or arm64. The build runs on an x86_64 host (the pinned Zig
# is an x86_64 build); arm64 is a cross build. Zig brings musl and the
# kernel headers. OUT (default .work/vm/passt/ARCH) gets:
#   passt-linux-ARCH       the program (one file, static)
#   passt-VERSION.tar.xz   the source: upstream with the patches applied
#   passt-linux-ARCH.BUILDINFO.txt, SHA256SUMS
# vm/passt/check.sh checks a build on its host.
# Exit codes: 0 built, 1 a step failed, 2 a pin is wrong, 64 usage.
set -euo pipefail

[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 amd64|arm64 [OUT]" >&2; exit 64; }
arch=$1
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${PODOS_WORK:-$repo/.work/vm}"
. "$repo/kernels/lib.sh"
. "$here/pin.env"
case $arch in
amd64) triple=x86_64-linux-musl machine='X86-64' ;;
arm64) triple=aarch64-linux-musl machine='AArch64' ;;
*) die "unknown arch $arch" 64 ;;
esac
[ "$(uname -m)" = x86_64 ] || die "build on an x86_64 host (the pinned Zig is x86_64)" 64
out="${2:-$work/passt/$arch}"
tools="$work/tools"
src="$work/passt/src"
version="$PASST_VERSION.$PASST_REBUILD"

ensure_zig "$tools"
log "passt $version for $triple"
rm -rf "$src" && mkdir -p "$src"
git -C "$src" init -q
git -C "$src" fetch -q --depth 1 "$PASST_REPO" "$PASST_COMMIT"
git -C "$src" -c advice.detachedHead=false -c core.autocrlf=false checkout -q FETCH_HEAD
[ "$(git -C "$src" rev-parse HEAD)" = "$PASST_COMMIT" ] || die "$PASST_REPO did not give $PASST_COMMIT" 2
SOURCE_DATE_EPOCH="$(git -C "$src" log -1 --format=%ct)"
export SOURCE_DATE_EPOCH
for p in "$here"/patches/*.patch; do
	log "patch ${p##*/}"
	git -C "$src" apply --index "$p" || die "patch does not apply: ${p##*/}"
done

# PAGE_SIZE is that of the hosts: 4 KiB on both. The Makefile asks getconf.
cflags="-static -s -ffile-prefix-map=$src=/build/passt"
# On x86_64 passt looks for a passt.avx2 beside it and runs that. One file
# has none, and the compiler-rt of Zig has no CPU model for the question.
[ "$arch" != amd64 ] || cflags="$cflags -D__builtin_cpu_supports(x)=0"
make -s -C "$src" passt TARGET="$triple" VERSION="$version-podos" \
	CC="$tools/zig/zig cc -target $triple" CFLAGS="'${cflags// /\' \'}'" >/dev/null

rm -rf "$out" && mkdir -p "$out"
install -m 0755 "$src/passt" "$out/passt-linux-$arch"
READELF="${READELF:-readelf}" "$repo/scripts/check-static.sh" "$out/passt-linux-$arch" >/dev/null || die "passt is not static"
"${READELF:-readelf}" -h "$out/passt-linux-$arch" | grep "Machine:.*$machine" >/dev/null || die "passt is not an $machine program"
git -C "$src" archive --prefix="passt-$version/" --mtime="@$SOURCE_DATE_EPOCH" "$(git -C "$src" write-tree)" |
	xz -T1 -9 >"$out/passt-$version.tar.xz"
{
	echo "passt $version ($PASST_REPO commit $PASST_COMMIT) for $triple, Zig $ZIG_VERSION"
	echo "build-flags: make passt CFLAGS=\"${cflags//$src/SRC}\"; SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH"
	(cd "$here" && sha256sum pin.env build.sh patches/*.patch)
} >"$out/passt-linux-$arch.BUILDINFO.txt"
(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
log "artifacts in $out"
cat "$out/SHA256SUMS"
