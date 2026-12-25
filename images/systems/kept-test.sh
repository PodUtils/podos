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

mkdir -p "$t/kernels" "$t/images/systems/arch" "$t/images/systems/alpine" "$t/mirror/core" "$t/mirror/extra" "$t/mirror/x86_64" "$t/mirror/aarch64"
cp "$repo/kernels/lib.sh" "$repo/kernels/toolchain.env" "$t/kernels/"
cp "$here/kept.sh" "$t/images/systems/"
kept="$t/images/systems/kept.sh"
url="file://$t"
if command -v cygpath >/dev/null; then url="file:///$(cygpath -m "$t")"; fi
echo "ARCH_MIRROR=$url/mirror" >"$t/images/systems/arch/system.env"
one='core/a+b-1.0-1-any.pkg.tar.xz' two='extra/c-2-1-aarch64.pkg.tar.xz'
# package PATH NAME LICENCE: a file with a .PKGINFO, as pacman and apk have it.
package() {
	printf 'pkgname = %s\nlicense = %s\nurl = https://example.org/%s\n' "$2" "$3" "$2" >"$t/.PKGINFO"
	case "$1" in *.apk) tar -C "$t" -czf "$t/mirror/$1" .PKGINFO ;; *) tar -C "$t" -cJf "$t/mirror/$1" .PKGINFO ;; esac
}
package "$one" a+b MIT
package "$two" c 'GPL-2.0-only OR MIT'
sum() { sha256sum <"$1" | cut -c1-64; }
line() { printf '%s %s %s\n' "$(sum "$t/mirror/$1")" "$(stat -c %s "$t/mirror/$1")" "$1"; }
line "$one" >"$t/images/systems/arch/packages.lock"
{ line "$one"; line "$two"; } >"$t/images/systems/arch/features.lock"
env="$t/images/systems/arch/kept.env"
run() { # run NAME MODE...: kept.sh with a cache of its own; prints the exit code
	local rc=0
	PODOS_FETCH_WAIT=0 PODOS_DL="$t/dl-$1" KEPT_BASE="$url/releases" bash "$kept" "${@:2}" >"$t/log" 2>&1 || rc=$?
	echo "$rc"
}
count() { find "$1" -type f | wc -l | tr -d ' '; }

say "$(run none check arch)" 1 "locks with no release fail the check"
say "$(run none get arch)" 0 "and a build takes the files from the mirror"
say "$(count "$t/dl-none")" 0 "with an empty cache"
say "$(run put put arch "$t/out")" 0 "put takes the files from the mirror"
tar=$(basename "$t"/out/arch-packages-*.tar)
atag=$(cat "$t/out/tag")
say "$atag/$tar" "packages-arch-${tar:14:12}/arch-packages-${tar:14:12}.tar" "the tag has the name of the content"
mkdir -p "$t/releases/download/$atag"
say "$(tar -tf "$t/out/$tar" | tr '\n' ' ')" "a+b-1.0-1-any.pkg.tar.xz c-2-1-aarch64.pkg.tar.xz " "the tar has each file once"
mkdir "$t/x" && tar -xf "$t/out/$tar" -C "$t/x"
say "$(cd "$t/x" && sha256sum -c --quiet "$t/out/${tar%.tar}.txt" >/dev/null 2>&1 && echo good)" good "the SHA-256 list fits the tar"
say "$(cut -f2 "$t/out/${tar%.tar}.licenses.txt" | tr '\n' ';')" "MIT;GPL-2.0-only OR MIT;" "the list of licences has each package"
say "$(run put check arch)" 0 "the check knows the release now"
first=$(sum "$t/out/$tar")
say "$(run put put arch "$t/out2")" 0 "put again"
say "$(sum "$t/out2/$tar")" "$first" "gives the same bytes"

say "$(run early get arch)" 0 "a release that does not answer: the build asks the mirror"
say "$(count "$t/dl-early")" 0 "with an empty cache"
mv "$t/mirror/$one" "$t/one"
cp "$t/out/$tar" "$t/releases/download/$atag/"
say "$(run new get arch)" 0 "get after the mirror has dropped a file"
say "$(count "$t/dl-new")" 2 "the cache has both files, and not the tar"
say "$(run new put arch "$t/out3")" 0 "put needs no mirror then"
say "$(run other put arch "$t/out4")" 1 "put with an empty cache names the missing file"

cp "$env" "$t/env"
echo changed >>"$t/releases/download/$atag/$tar"
say "$(run wrong get arch)" 2 "a changed tar is refused"
echo changed >"$t/x/c-2-1-aarch64.pkg.tar.xz"
tar -C "$t/x" -cf "$t/releases/download/$atag/$tar" .
sed -i "s/^PACKAGES_SHA256=.*/PACKAGES_SHA256=$(sum "$t/releases/download/$atag/$tar")/" "$env"
say "$(run inner get arch)" 2 "a changed file in the tar is refused"
rm "$t/x/c-2-1-aarch64.pkg.tar.xz"
tar -C "$t/x" -cf "$t/releases/download/$atag/$tar" .
sed -i "s/^PACKAGES_SHA256=.*/PACKAGES_SHA256=$(sum "$t/releases/download/$atag/$tar")/" "$env"
say "$(run short get arch)" 1 "a tar with a missing file is refused"
cp "$t/env" "$env"
line "$two" >"$t/images/systems/arch/features.lock"
line "$two" >"$t/images/systems/arch/packages.lock"
say "$(run moved check arch)" 1 "a lock that changed without a new release fails the check"

# Alpine: the static apk of both build machines has one file name.
package x86_64/apk-1.apk apk-x86 GPL-2.0-only
package aarch64/apk-1.apk apk-arm GPL-2.0-only
package core/d-1.apk d MIT
cat >"$t/images/systems/alpine/system.env" <<P
ALPINE_MIRROR=$url/mirror
APK_URL_AMD64=$url/mirror/x86_64/apk-1.apk
APK_SHA256_AMD64=$(sum "$t/mirror/x86_64/apk-1.apk")
APK_URL_ARM64=$url/mirror/aarch64/apk-1.apk
APK_SHA256_ARM64=$(sum "$t/mirror/aarch64/apk-1.apk")
P
printf '%s core/d-1.apk\n' "$(sum "$t/mirror/core/d-1.apk")" | tee "$t/images/systems/alpine/packages.lock" >"$t/images/systems/alpine/features.lock"
say "$(run apk put alpine "$t/out")" 0 "put for Alpine"
say "$(tar -tf "$t"/out/alpine-packages-*.tar | tr '\n' ' ')" "amd64/apk-1.apk arm64/apk-1.apk d-1.apk " "the tar has the static apk of both machines"
atag=$(cat "$t/out/tag")
mkdir -p "$t/releases/download/$atag"
cp "$t"/out/alpine-packages-*.tar "$t/releases/download/$atag/"
rm -r "$t/mirror"
say "$(run apk2 get alpine)" 0 "get for Alpine with no mirror"
say "$(sum "$t/dl-apk2/amd64/apk-1.apk")" "$(sed -n 's/^APK_SHA256_AMD64=//p' "$t/images/systems/alpine/system.env")" "each machine finds its own"
say "$(run usage get debian)" 64 "a system without locks is a usage error"
say "$(run usage put arch)" 64 "put without a directory is a usage error"
exit "$bad"
