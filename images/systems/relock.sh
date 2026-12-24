#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Move the pins of a system whose mirror drops old versions to the packages of
# today: packages.lock, features.lock and system.env.
#
#   images/systems/relock.sh arch|alpine OUT TAG
#
# It changes the three files in images/systems/SYSTEM, and writes OUT/SYSTEM-packages-ID.tar
# and kept.env for the release TAG (kept.sh put). With the same packages as before it
# changes nothing. Build and check the system before a commit. Needs curl, python3, gpg, gpgv and dpkg, and about 3 GB of disk.
# Variables: PODOS_WORK, PODOS_DL. Exit codes: 0 done, 1 a step failed, 2 a checksum
# is wrong, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
system="${1:-}" out="${2:-}" tag="${3:-}"
case "$system:${out:+out}:${tag:+tag}" in arch:out:tag | alpine:out:tag) ;; *) echo "usage: $0 arch|alpine OUT TAG" >&2; exit 64 ;; esac
work="${PODOS_WORK:-$repo/.work/images}"
export PODOS_DL="${PODOS_DL:-$work/dl}"
. "$repo/kernels/lib.sh"
d="$here/$system"
. "$d/system.env"
mkdir -p "$PODOS_DL"
t=$(mktemp -d)
trap 'rm -r "${t:?}"' EXIT
day=$(date -u +%Y%m%d)
epoch=$(date -u -d "$day" +%s)

cp "$d/system.env" "$t/system.env.old"

# One list for features.lock: the packages of the image and of each feature.
{
	grep -v -e '^#' -e '^$' "$d/packages.list"
	python3 -I -c 'import json, sys
for v in json.load(open(sys.argv[1])).values(): print("\n".join(v["packages"]))' "$d/features.json"
	cat "$here"/features/*/packages."$system" 2>/dev/null | grep -v -e '^#' -e '^$' || true
} | LC_ALL=C sort -u >"$t/all.list"

# set_env NAME VALUE: one line of system.env.
set_env() {
	grep -q "^$1=" "$d/system.env" || die "no $1 in system.env"
	sed -i "s|^$1=.*|$1=$2|; s|^# .* 00:00:00 UTC: the time stamp|# $(date -u -d "$day" +%F) 00:00:00 UTC: the time stamp|" "$d/system.env"
}

case "$system" in
arch)
	# The keys come from the package that the old lock names. The mirror can have
	# dropped it.
	"$here/kept.sh" get arch
	read -r sum _ path < <(grep '/archlinuxarm-keyring-' "$d/packages.lock")
	tar -xJf "$(fetch "$ARCH_MIRROR/$path" "$sum")" -C "$t" usr/share/pacman/keyrings/archlinuxarm.gpg
	key="$t/usr/share/pacman/keyrings/archlinuxarm.gpg"
	python3 -I "$d/lock.py" "$ARCH_MIRROR" "$t/all.list" "$key" "$PODOS_DL" >"$t/features.lock"
	python3 -I "$d/lock.py" "$ARCH_MIRROR" "$d/packages.list" "$key" "$PODOS_DL" >"$t/packages.lock"
	set_env ARCH_DAY "$day"
	set_env SYSTEM_VERSION "$(date -u -d "$day" +%Y.%m.%d)"
	;;
alpine)
	# The static apk is a package too.
	for a in "x86_64 AMD64" "aarch64 ARM64"; do
		read -r cpu name <<<"$a"
		v=$(curl -qfsSL --retry 5 "$ALPINE_MIRROR/main/$cpu/APKINDEX.tar.gz" | tar -xzO APKINDEX 2>/dev/null |
			awk '/^P:/ { p = $0 == "P:apk-tools-static" } /^V:/ && p { print substr($0, 3); p = 0 }')
		[ -n "$v" ] || die "no apk-tools-static for $cpu"
		url="$ALPINE_MIRROR/main/$cpu/apk-tools-static-$v.apk"
		sum=$(curl -qfsSL --retry 5 "$url" | sha256sum | cut -c1-64)
		set_env "APK_URL_$name" "$url"
		set_env "APK_SHA256_$name" "$sum"
	done
	"$d/lock.sh" "$PODOS_DL" "$t/all.list" >"$t/features.lock"
	"$d/lock.sh" "$PODOS_DL" >"$t/packages.lock"
	;;
esac
set_env SOURCE_DATE_EPOCH "$epoch"
[ -s "$t/packages.lock" ] && [ -s "$t/features.lock" ] || die "an empty lock"
# The image and its features come from one day: each line of the one is in the other.
[ -z "$(LC_ALL=C comm -23 <(LC_ALL=C sort "$t/packages.lock") <(LC_ALL=C sort "$t/features.lock"))" ] || die "the mirror changed between the two locks: run it again"
same=yes
for f in packages.lock features.lock; do cmp -s "$t/$f" "$d/$f" || same=no; done
cp "$t/packages.lock" "$t/features.lock" "$d/"
if [ "$same" = yes ] && "$here/kept.sh" check "$system" 2>/dev/null; then
	cp "$t/system.env.old" "$d/system.env"
	log "$system: the packages have not changed"
	exit 0
fi
"$here/kept.sh" put "$system" "$out" "$tag"
log "$system: $(wc -l <"$d/packages.lock") packages, $(wc -l <"$d/features.lock") with the features"
