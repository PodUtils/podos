#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Write packages.lock: each package of the Alpine image with its
# dependencies, as "SHA-256 REPO/FILE". apk itself finds the dependencies
# and checks the signature of the index; the build checks that of each
# package again. Keep CACHE with the lock: the mirror removes old packages.
#
#   images/systems/alpine/lock.sh CACHE [LIST] >packages.lock      (a host with dpkg)
#
# LIST is packages.list, or a file with the packages of the features too.
#
# Exit codes: 0 done, 1 a step failed, 2 a checksum is wrong.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
cache="$(realpath -m "$1")" list="$(realpath "${2:-$here/packages.list}")"
. "$here/../../../kernels/lib.sh"
. "$here/system.env"
export PODOS_DL="$cache"
t=$(mktemp -d)
trap 'rm -r "${t:?}"' EXIT
# The file has one name for both machines (kept.sh).
case $(dpkg --print-architecture) in
amd64) apk=$(PODOS_DL="$PODOS_DL/amd64" fetch "$APK_URL_AMD64" "$APK_SHA256_AMD64") ;;
arm64) apk=$(PODOS_DL="$PODOS_DL/arm64" fetch "$APK_URL_ARM64" "$APK_SHA256_ARM64") ;;
*) die "no static apk for this machine" ;;
esac
tar -xzf "$apk" -C "$t" sbin/apk.static 2>/dev/null
tar -xzf "$(fetch "$ALPINE_ROOTFS_URL" "$ALPINE_ROOTFS_SHA256")" -C "$t" ./usr/share/apk/keys
mapfile -t want < <(grep -v -e '^#' -e '^$' "$list")
apk() {
	"$t/sbin/apk.static" --arch aarch64 --root "$t/root" --keys-dir "$t/usr/share/apk/keys/aarch64" \
		-X "$ALPINE_MIRROR/main" -X "$ALPINE_MIRROR/community" "$@"
}
apk add --quiet --initdb --usermode
# With --quiet it prints no address.
apk fetch --simulate --url --recursive "${want[@]}" | grep '^https\?:' | LC_ALL=C sort >"$t/urls"
[ -s "$t/urls" ] || die "apk names no package"
while read -r url; do
	f="$cache/${url##*/}"
	[ -f "$f" ] || { curl -qfsSL --retry 5 -o "$f.part" "$url" && mv "$f.part" "$f"; }
	printf '%s %s\n' "$(sha256sum <"$f" | cut -c1-64)" "${url#"$ALPINE_MIRROR"/}"
done <"$t/urls"
