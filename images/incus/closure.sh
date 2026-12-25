#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Make the offline bundle of the Incus container profile for one base
# image and one architecture (images/README.md, "The Incus profile"). This
# builds no Incus: it resolves the Debian package closure of incus-base,
# incus-client and dnsmasq-base against the dpkg state of the base image and the Debian
# snapshot of images/pin.env, checks each .deb against the signed index of
# the snapshot, and writes a manifest bound to the base image.
#
#   images/incus/closure.sh BASE.ext4 IMAGE ARCH OUTDIR
#
#   BASE.ext4  the decompressed ext4 of the base image (IMAGE-ARCH.ext4.zst
#              of a release); it is read with debugfs, not mounted
#   IMAGE      the name in /etc/podos-image of the base (agent-box)
#   ARCH       amd64 or arm64
#   OUTDIR     gets incus-IMAGE-ARCH.erofs (the bundle),
#              incus-IMAGE-ARCH.manifest (a copy of its MANIFEST) and
#              SHA256SUMS
#
# Needs root (apt-get with a private state directory), apt, sqv, curl,
# debugfs, dpkg-deb, xz and mkfs.erofs. INCUS_ROOTS replaces the root
# packages ("incus-base incus-client dnsmasq-base"). PODOS_WORK holds the downloads
# (default .work/incus).
# Exit codes: 0 done, 1 a step failed, 2 a hash or a signature is wrong,
# 3 the base image is not IMAGE ARCH, 64 usage.
set -euo pipefail

[ $# -eq 4 ] || { echo "usage: $0 BASE.ext4 IMAGE ARCH OUTDIR" >&2; exit 64; }
base="$1" image="$2" arch="$3" out="$4"
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
. "$here/../pin.env"
die() { echo "closure.sh: $1" >&2; exit "${2:-1}"; }
log() { printf '=== [%s] %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
case "$arch" in
amd64 | arm64) ;;
*) die "unknown arch $arch (amd64 or arm64)" 64 ;;
esac
[ -f "$base" ] || die "no base image $base" 64
for t in apt-get sqv curl debugfs dpkg-deb xz mkfs.erofs sha256sum; do
	command -v "$t" >/dev/null || die "the tool $t is not installed"
done
roots="${INCUS_ROOTS:-incus-base incus-client dnsmasq-base}"
fixture=busybox-static
work="${PODOS_WORK:-$repo/.work/incus}/$image-$arch"
# chroot.sh has started the mirror: the chroot has no python3.
. "$here/../tools/mirror.sh"
mirror_start
snap="$PODOS_MIRROR/archive"
rm -rf "$work/base" "$work/apt" "$work/tree"
mkdir -p "$work/base/admin/updates" "$work/apt" "$work/dl" "$out"

# 1. The base: its name, its dpkg status and its archive keyring, read
# from the ext4 file with debugfs.
dump() { debugfs -R "dump $1 $2" "$base" >/dev/null 2>&1 && [ -s "$2" ] || die "cannot read $1 of $base" 3; }
dump /etc/podos-image "$work/base/podos-image"
got="$(tr -d '\n' <"$work/base/podos-image")"
[ "$got" = "$image" ] || die "image mismatch: $base is $got, not $image" 3
dump /var/lib/dpkg/status "$work/base/admin/status"
key=/usr/share/keyrings/debian-archive-keyring.pgp
# The keyring must be a regular file: debugfs dumps a symbolic link as
# its target path, not as the keys.
grep -q 'Type: regular' < <(debugfs -R "stat $key" "$base" 2>/dev/null) ||
	die "$key of $base is not a regular file" 3
dump "$key" "$work/base/keyring.pgp"
got="$(awk '/^Package: base-files$/ { p = 1 } p && /^Architecture:/ { print $2; exit }' "$work/base/admin/status")"
[ "$got" = "$arch" ] || die "arch mismatch: the base-files of $base is $got, not $arch" 3
# The same hash as packages_sha256 of /usr/lib/podos/verify and as the
# IMAGE-ARCH.packages.txt of a release.
pkgsum="$(awk '/^Package:/ { p = $2 } /^Version:/ { print p " " $2 }' "$work/base/admin/status" |
	LC_ALL=C sort | sha256sum | cut -c1-64)"
basesum="$(sha256sum <"$base" | cut -c1-64)"

# 2. The signed index of the snapshot: each InRelease is checked with the
# keyring of the base image, each Packages.xz against its InRelease.
# index NAME URL: the files go to $work/dl/NAME.
sources=("trixie $snap/debian/$DEBIAN_SNAPSHOT/dists/$DEBIAN_SUITE"
	"trixie-updates $snap/debian/$DEBIAN_SNAPSHOT/dists/$DEBIAN_SUITE-updates"
	"trixie-security $snap/debian-security/$DEBIAN_SNAPSHOT/dists/$DEBIAN_SUITE-security")
index() {
	local name="$1" url="$2" d="$work/dl/$1" verified="$work/base/$1.Release" want size got
	mkdir -p "$d"
	log "index $name: $url"
	curl -qfsSL --retry 4 --retry-delay 5 -o "$d/InRelease" "$url/InRelease" || die "download failed: $url/InRelease"
	sqv --keyring "$work/base/keyring.pgp" --cleartext --output "$verified" "$d/InRelease" >/dev/null 2>&1 ||
		die "the signature of $url/InRelease is not valid for the keyring of the base" 2
	read -r want size < <(awk -v f="main/binary-$arch/Packages.xz" \
		'/^SHA256:/ { s = 1; next } /^[^ ]/ { s = 0 } s && $3 == f { print $1, $2; exit }' "$verified")
	[ -n "${want:-}" ] || die "no main/binary-$arch/Packages.xz in $url/InRelease" 2
	curl -qfsSL --retry 4 --retry-delay 5 -o "$d/Packages.xz" "$url/main/binary-$arch/Packages.xz" ||
		die "download failed: $url/main/binary-$arch/Packages.xz"
	got="$(sha256sum <"$d/Packages.xz" | cut -c1-64)"
	[ "$got" = "$want" ] && [ "$(stat -c %s "$d/Packages.xz")" = "$size" ] ||
		die "the Packages.xz of $name has sha256 $got, InRelease gives $want" 2
	# NAME PACKAGE VERSION ARCH SIZE SHA256 FILENAME, one line per stanza.
	xz -dc "$d/Packages.xz" | awk -v n="$name" '
		/^Package:/ { p = $2 } /^Version:/ { v = $2 } /^Architecture:/ { a = $2 }
		/^Size:/ { z = $2 } /^SHA256:/ { h = $2 } /^Filename:/ { f = $2 }
		/^$/ { if (p != "") print n, p, v, a, z, h, f; p = "" }
		END { if (p != "") print n, p, v, a, z, h, f }' >>"$work/dl/signed.txt"
}
rm -f "$work/dl/signed.txt"
for s in "${sources[@]}"; do
	# shellcheck disable=SC2086
	index $s
done

# 3. The closure: APT with the dpkg status of the base, the same snapshot
# and the keyring of the base; no recommends, no suggests.
a="$work/apt"
mkdir -p "$a/lists/partial" "$a/archives/partial" "$a/etc/apt.conf.d" "$a/etc/preferences.d"
: >"$a/etc/sources.list"
for s in "${sources[@]}"; do
	set -- $s
	printf 'deb [signed-by=%s check-valid-until=no] %s %s main\n' "$work/base/keyring.pgp" \
		"${2%/dists/*}" "${2##*/}" >>"$a/etc/sources.list"
done
cat >"$a/apt.conf" <<EOF
Dir::State "$a";
Dir::State::lists "$a/lists";
Dir::State::status "$work/base/admin/status";
Dir::Cache "$a";
Dir::Cache::archives "$a/archives";
Dir::Etc "$a/etc";
Dir::Etc::sourcelist "$a/etc/sources.list";
Dir::Etc::sourceparts "$a/etc/sources.list.d";
Dir::Etc::parts "$a/etc/apt.conf.d";
Dir::Etc::preferencesparts "$a/etc/preferences.d";
APT::Architecture "$arch";
APT::Architectures { "$arch"; };
APT::Install-Recommends "false";
APT::Install-Suggests "false";
APT::Sandbox::User "root";
Acquire::Languages "none";
Acquire::Check-Valid-Until "false";
EOF
export APT_CONFIG="$a/apt.conf"
log "apt-get update (snapshot $DEBIAN_SNAPSHOT)"
apt-get -q update >"$a/update.log" 2>&1 || { tail -n 20 "$a/update.log" >&2; die "apt-get update failed"; }
# shellcheck disable=SC2086
apt-get -q -s install --no-install-recommends $roots >"$a/plan.log" 2>&1 ||
	{ tail -n 20 "$a/plan.log" >&2; die "APT cannot resolve $roots on $image $arch"; }
# Inst NAME (VERSION ...): the packages of the closure, in APT order.
awk '/^Inst / { gsub(/\(/, "", $3); print $2, $3 }' "$a/plan.log" >"$a/closure.txt"
[ -s "$a/closure.txt" ] || die "the closure of $roots is empty"
log "closure: $(wc -l <"$a/closure.txt") packages"
# shellcheck disable=SC2086
apt-get -q -y install --download-only --no-install-recommends $roots >"$a/download.log" 2>&1 ||
	{ tail -n 20 "$a/download.log" >&2; die "the download of the closure failed"; }
(cd "$a/archives" && apt-get -q download "$fixture") >"$a/fixture.log" 2>&1 ||
	{ tail -n 20 "$a/fixture.log" >&2; die "the download of $fixture failed"; }

# 4. The bundle tree: each .deb is checked against the signed index.
t="$work/tree/podos-incus"
mkdir -p "$t/debs" "$t/fixture" "$t/index"
m="$t/MANIFEST"
{
	echo "podos-incus-manifest 1"
	echo "image $image"
	echo "arch $arch"
	echo "base-packages-sha256 $pkgsum"
	echo "base-ext4-sha256 $basesum"
	echo "snapshot $DEBIAN_SNAPSHOT"
	echo "roots ${roots// /,}"
} >"$m"
for s in "${sources[@]}"; do
	set -- $s
	mkdir -p "$t/index/$1"
	cp "$work/dl/$1/InRelease" "$work/dl/$1/Packages.xz" "$t/index/$1/"
	echo "index $1 $(sha256sum <"$t/index/$1/InRelease" | cut -c1-64) $(sha256sum <"$t/index/$1/Packages.xz" | cut -c1-64)" >>"$m"
done
# add KIND NAME VERSION DIR: find the .deb, check it, copy it, add a line.
add() {
	local kind="$1" p="$2" v="$3" dir="$4" f rec got size
	f="$(find "$a/archives" -maxdepth 1 -name "${p}_*.deb" | while read -r x; do
		if [ "$(dpkg-deb -f "$x" Version)" = "$v" ]; then echo "$x"; fi; done | sed -n 1p)"
	[ -n "$f" ] || die "no .deb of $p $v in the download"
	rec="$(awk -v p="$p" -v v="$v" -v a="$arch" '$2 == p && $3 == v && ($4 == a || $4 == "all") { print; exit }' "$work/dl/signed.txt")"
	[ -n "$rec" ] || die "$p $v is not in the signed index of the snapshot" 2
	set -- $rec
	got="$(sha256sum <"$f" | cut -c1-64)" size="$(stat -c %s "$f")"
	[ "$got" = "$6" ] && [ "$size" = "$5" ] || die "bad digest: ${f##*/}: sha256 $got, the signed index gives $6" 2
	cp "$f" "$t/$dir/"
	echo "$kind $p $v $4 $size $got $dir/${f##*/} $1" >>"$m"
}
while read -r p v; do add deb "$p" "$v" debs; done <"$a/closure.txt"
v="$(awk -v p="$fixture" '$1 ~ "^" p "_" { print }' <(cd "$a/archives" && ls))"
add fixture "$fixture" "$(dpkg-deb -f "$a/archives/$v" Version)" fixture
install -m 0755 "$here/incus-offline" "$t/incus-offline"
install -m 0644 "$here/preseed.yaml" "$t/preseed.yaml"
for f in incus-offline preseed.yaml; do echo "file $(sha256sum <"$t/$f" | cut -c1-64) $f" >>"$m"; done

# 5. The erofs bundle, deterministic: the time stamp and the UUID of
# pin.env and the name.
id="incus-$image-$arch"
uuid="$(printf '%s' "podos-$id" | sha256sum | sed -E 's/^(.{8})(.{4})(.{4})(.{4})(.{12}).*/\1-\2-\3-\4-\5/')"
find "$work/tree" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
rm -f "$out/$id.erofs"
mkfs.erofs --quiet -zlz4hc -T "$SOURCE_DATE_EPOCH" -U "$uuid" -L podos-incus --all-root \
	"$out/$id.erofs" "$work/tree" || die "mkfs.erofs failed"
cp "$m" "$out/$id.manifest"
(cd "$out" && sha256sum -- "$id.erofs" "$id.manifest" >SHA256SUMS)
log "bundle $out/$id.erofs"
awk '$1 == "deb" || $1 == "fixture" { n++; s += $5; print $1, $2, $3, $5 } END { printf "%d files, %d bytes\n", n, s }' "$m"
