#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The table test of kept.sh with small locks, a mirror and a release in a
# temporary directory (file URLs, no network).
#
#   images/systems/kept-test.sh
#
# Exit codes: 0 each case holds, 1 a case failed.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
t=$(mktemp -d)
trap 'rm -r "${t:?}"' EXIT
bad=0
say() { if [ "$1" = "$2" ]; then echo "kept-test: $3: pass"; else echo "kept-test: $3: fail: got '$1', not '$2'" >&2; bad=1; fi; }

mkdir -p "$t/kernels" "$t/images/systems/arch" "$t/mirror/core" "$t/mirror/extra" "$t/releases/latest/download" "$t/releases/download/old"
cp "$repo/kernels/lib.sh" "$repo/kernels/toolchain.env" "$t/kernels/"
cp "$here/kept.sh" "$t/images/systems/"
kept="$t/images/systems/kept.sh"
url="file://$t"
if command -v cygpath >/dev/null; then url="file:///$(cygpath -m "$t")"; fi
echo "ARCH_MIRROR=$url/mirror" >"$t/images/systems/arch/system.env"
one='core/a+b-1.0-1-any.pkg.tar.xz' two='extra/c-2-1-aarch64.pkg.tar.xz'
echo first >"$t/mirror/$one"
echo second >"$t/mirror/$two"
line() { printf '%s %s %s\n' "$(sha256sum <"$t/mirror/$1" | cut -c1-64)" "$(stat -c %s "$t/mirror/$1")" "$1"; }
line "$one" >"$t/images/systems/arch/packages.lock"
{ line "$one"; line "$two"; } >"$t/images/systems/arch/features.lock"
run() { # run NAME MODE...: kept.sh with a cache of its own; prints the exit code
	local rc=0
	PODOS_FETCH_WAIT=0 PODOS_DL="$t/dl-$1" KEPT_BASE="$url/releases" bash "$kept" "${@:2}" >"$t/log" 2>&1 || rc=$?
	echo "$rc"
}

say "$(run none get arch)" 0 "no release keeps the files: the build goes on"
say "$(find "$t/dl-none" -type f | wc -l | tr -d ' ')" 0 "and the cache stays empty"
say "$(run put put arch "$t/out")" 0 "put takes the files from the mirror"
tar=$(basename "$t"/out/arch-packages-*.tar)
say "$(tar -tf "$t/out/$tar" | tr '\n' ' ')" "a+b-1.0-1-any.pkg.tar.xz c-2-1-aarch64.pkg.tar.xz " "the tar has each file once"
mkdir "$t/x" && tar -xf "$t/out/$tar" -C "$t/x"
say "$(cd "$t/x" && sha256sum -c --quiet "$t/out/${tar%.tar}.txt" >/dev/null 2>&1 && echo good)" good "the SHA-256 list fits the tar"
first=$(sha256sum <"$t/out/$tar")
say "$(run put put arch "$t/out2")" 0 "put again"
say "$(sha256sum <"$t/out2/$tar")" "$first" "gives the same bytes"

rm "$t/mirror/$one"
cp "$t/out/$tar" "$t/releases/latest/download/"
say "$(run new get arch)" 0 "get after the mirror has dropped a file"
say "$(cat "$t/dl-new/${one##*/}" "$t/dl-new/${two##*/}" | tr '\n' ' ')" "first second " "the cache has both files"
say "$(run new put arch "$t/out3")" 0 "put needs no mirror then"
say "$(run other put arch "$t/out4")" 1 "put with an empty cache names the missing file"

mv "$t/releases/latest/download/$tar" "$t/releases/download/old/"
export KEPT_TAG=old
say "$(run tag get arch)" 0 "get from the release KEPT_TAG"
say "$(find "$t/dl-tag" -type f | wc -l | tr -d ' ')" 2 "and the cache has both files"
echo changed >"$t/x/c-2-1-aarch64.pkg.tar.xz"
tar -C "$t/x" -cf "$t/releases/download/old/$tar" .
say "$(run wrong get arch)" 2 "a changed file in the tar is refused"
rm "$t/x/c-2-1-aarch64.pkg.tar.xz"
(cd "$t/x" && tar -cf "$t/releases/download/old/$tar" -- *)
say "$(run short get arch)" 1 "a tar with a missing file is refused"
say "$(run usage get debian)" 64 "a system without locks is a usage error"
exit "$bad"
