#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# One job of images.yml for the systems of this directory, on an arm64 host with
# docker. What a host needs is in $PODOS_WORK/out/NAME-arm64 at the end.
#
#   images/systems/ci.sh ubuntu|arch|alpine
#   images/systems/ci.sh debian-features [SELECTION...]    (default: dev)
#
# Exit codes: 0 done, 1 a step failed, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
export PODOS_WORK="${PODOS_WORK:-$repo/.work/images}"
name="${1:-}"
case "$name" in
ubuntu | arch | alpine) exec "$here/build.sh" "$name" ;;
debian-features) shift ;;
*) sed -n '3,9s/^# \{0,1\}//p' "$0" >&2; exit 64 ;;
esac
[ $# -gt 0 ] || set -- dev
out="$PODOS_WORK/out/debian-features-arm64" root="$PODOS_WORK/arm64/root-web.tar"
"$repo/images/tools/container.sh" arm64 "$repo/images/build.sh" web arm64 roots
mkdir -p "$out" "$PODOS_WORK/systems/debian"
"$repo/images/web/kwroot.sh" build "$root" "$out/web-arm64.kwroot"
cp "$root" "$PODOS_WORK/systems/debian/root.tar"
"$here/features.sh" debian "$here/features" "$@"
cp "$PODOS_WORK"/systems/debian/layers/*.erofs "$PODOS_WORK"/systems/debian/layers/*.json "$out/"
(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS && cat SHA256SUMS)
