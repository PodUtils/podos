#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# One job of images.yml for the systems of this directory, on an arm64 host with
# docker. What a host needs is in $PODOS_WORK/out/NAME-arm64 at the end.
#
#   images/systems/ci.sh ubuntu|arch|alpine
#   images/systems/ci.sh debian-features [SELECTION...]    (default: code containers docker)
#
# Variables: PODOS_WORK; FEATURES, a directory with more features beside those of
# this one, for example the desktop of a host page.
# Exit codes: 0 done, 1 a step failed, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
export PODOS_WORK="${PODOS_WORK:-$repo/.work/images}"
name="${1:-}"
case "$name" in
ubuntu | arch | alpine) exec "$here/build.sh" "$name" ;;
debian-features) shift ;;
*) sed -n '3,12s/^# \{0,1\}//p' "$0" >&2; exit 64 ;;
esac
[ $# -gt 0 ] || set -- code containers docker
out="$PODOS_WORK/out/debian-features-arm64" root="$PODOS_WORK/arm64/root-web.tar"
"$repo/images/tools/container.sh" arm64 "$repo/images/build.sh" web arm64 roots
mkdir -p "$out" "$PODOS_WORK/systems/debian"
"$repo/images/web/kwroot.sh" build "$root" "$out/web-arm64.kwroot"
cp "$root" "$PODOS_WORK/systems/debian/root.tar"
# All features in one directory: their numbers must not collide.
all="$PODOS_WORK/systems/debian/features"
rm -rf "$all" && mkdir -p "$all"
cp -R "$here/features/." "$all/"
[ -z "${FEATURES:-}" ] || cp -R "$FEATURES/." "$all/"
# A file with only zeros is what a stop of a build machine leaves.
find "$all" -type f -size +0 | while read -r f; do
	[ -n "$(head -c 4096 "$f" | tr -d '\0' | head -c 1)" ] || { echo "ci.sh: only zeros in $f" >&2; exit 1; }
done
"$here/features.sh" debian "$all" "$@"
cp "$PODOS_WORK"/systems/debian/layers/*.erofs "$PODOS_WORK"/systems/debian/layers/*.json "$out/"
# The root, for tests of more selections on another machine.
zstd -q -T0 -10 -f "$root" -o "$out/debian-root.tar.zst"
(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS && cat SHA256SUMS)
