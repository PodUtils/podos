#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The packages of the Alpine image as a root tar. images/systems/build.sh runs
# it in the build container with system.env in the environment.
#
#   images/systems/alpine/packages.sh OUT.tar
#
# The static apk of the pinned release installs the files of packages.lock
# with no network, checks their signatures, and runs their scripts. A file
# comes from the mirror, or from $PODOS_DL when the mirror has a newer one
# (README.md). Exit codes: 0 done, 1 a step failed, 2 a wrong checksum.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
out="$1" work="$(dirname "$1")"
. "$repo/kernels/lib.sh"
t=$(mktemp -d)
root="$t/root"
mkdir -p "$root/dev" "$root/proc"
# The file has one name for both machines (kept.sh).
case $(dpkg --print-architecture) in
amd64) apk=$(PODOS_DL="${PODOS_DL:-$work/dl}/amd64" fetch "$APK_URL_AMD64" "$APK_SHA256_AMD64") ;;
arm64) apk=$(PODOS_DL="${PODOS_DL:-$work/dl}/arm64" fetch "$APK_URL_ARM64" "$APK_SHA256_ARM64") ;;
*) die "no static apk for this machine" ;;
esac
tar -xzf "$apk" -C "$t" sbin/apk.static 2>/dev/null
tar -xzf "$(fetch "$ALPINE_ROOTFS_URL" "$ALPINE_ROOTFS_SHA256")" -C "$t" ./usr/share/apk/keys
files=()
while read -r sum path; do files+=("$(fetch "$ALPINE_MIRROR/$path" "$sum")"); done <"$here/packages.lock"
log "Alpine $ALPINE_VERSION: ${#files[@]} packages"
mount -t proc proc "$root/proc"
mount --rbind /dev "$root/dev"
"$t/sbin/apk.static" --arch aarch64 --root "$root" --keys-dir "$t/usr/share/apk/keys/aarch64" --no-cache --no-network \
	--repositories-file /dev/null add --initdb "${files[@]}" >"$work/packages.log" 2>&1 ||
	{ tail -n 30 "$work/packages.log" >&2; die "apk failed (log: $work/packages.log)"; }
umount "$root/proc"
umount -R "$root/dev" 2>/dev/null || umount -l "$root/dev"
# apk pins a package that came from a file to that file. The user wants the
# names of the list, and the rest are dependencies.
grep -v -e '^#' -e '^$' "$here/packages.list" | LC_ALL=C sort >"$root/etc/apk/world"
"$t/sbin/apk.static" --arch aarch64 --root "$root" --keys-dir "$t/usr/share/apk/keys/aarch64" --repositories-file /dev/null --no-network info -v 2>/dev/null |
	LC_ALL=C sort >"$work/packages.txt"
[ -s "$work/packages.txt" ] || die "apk lists no package"
tar -C "$root" --numeric-owner --xattrs --xattrs-include='*' -cf "$out" .
rm -r "${t:?}"
