#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Make the features of a system as read-only layers (README.md, "Features").
#
#   images/systems/features.sh SYSTEM FEATURES SELECTION...
#
#   SYSTEM     debian, ubuntu, arch or alpine
#   FEATURES   a directory with one directory for each feature: feature.json,
#              packages.SYSTEM, files/ and hook.sh (both optional)
#   SELECTION  names of features with "+" between them, for example
#              desktop+firefox. Each selection that a host offers needs a layer
#              of its own, so list them all
#
# For each selection the real package manager installs the features, one after
# the other in the order of their numbers, in a copy of the root of the
# system. That root is the reference. From it come one layer for each feature
# (the files that it adds) and one small layer for the selection: the package
# database, the caches, the users, and whatever else depends on all of it.
# Output in $PODOS_WORK/systems/SYSTEM/layers: SYSTEM-FEATURE.erofs (label kwlayer-NN),
# SYSTEM-SELECTION.select.erofs and SYSTEM-SELECTION.json, which names the layers with
# their SHA-256 in order, and in `base` the hash of the root: the id of an image ends
# with its first 16 digits. A file name has "_" for the "+" of a selection.
# Variables: PODOS_WORK, BASE (the root tar of the system; default that of
# build.sh). Exit codes: 0 done, 1 a step failed, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
[ $# -ge 3 ] || { sed -n '3,27s/^# \{0,1\}//p' "$0" >&2; exit 64; }
system=$1 features=$(realpath "$2")
shift 2
export PODOS_WORK="${PODOS_WORK:-$repo/.work/images}"
w="$PODOS_WORK/systems/$system/layers"
. "$repo/kernels/lib.sh"
. "$repo/images/pin.env"
# shellcheck source=images/systems/alpine/system.env
[ ! -f "$here/$system/system.env" ] || . "$here/$system/system.env"
export SOURCE_DATE_EPOCH
base="${BASE:-$PODOS_WORK/systems/$system/root.tar}"
[ -f "$base" ] || die "no root of $system: $base"
mkdir -p "$w"

field() { python3 -I -c 'import json, sys; v = json.load(open(sys.argv[1])).get(sys.argv[2], ""); print(" ".join(v) if isinstance(v, list) else v)' "$features/$1/feature.json" "$2"; }
# sorted SELECTION: its features with what they need, in the order of the numbers
sorted() {
	local f n todo=${1//+/ } seen=' '
	while :; do
		# shellcheck disable=SC2086 # words
		set -- $todo
		[ $# -gt 0 ] || break
		f=$1; shift; todo="$*"
		case $seen in *" $f "*) continue ;; esac
		[ -f "$features/$f/feature.json" ] || die "no feature $f" 64
		seen="$seen$f "
		todo="$todo $(field "$f" needs)"
	done
	for f in $seen; do echo "$(field "$f" layer) $f"; done | sort -n | cut -d' ' -f2 | paste -sd+ -
}
# numbers: each feature has two digits of its own below 99, and what it needs
# has a lower number. The initramfs takes nothing else.
numbers() {
	local f n x used=' '
	for f in "$features"/*/; do
		f=$(basename "$f") n=$(field "$f" layer)
		case $n in 99 | *[!0-9]*) n='' ;; [0-9][0-9]) ;; *) n='' ;; esac
		[ -n "$n" ] || die "$f: layer in feature.json must have two digits, below 99" 64
		case $used in *" $n "*) die "$f: the number $n is taken" 64 ;; esac
		used="$used$n "
		for x in $(field "$f" needs); do [ "$(field "$x" layer)" -lt "$n" ] || die "$f needs $x, which has a higher number" 64; done
	done
}
numbers
# inputs PARENT.tar FEATURE: what the root of a feature depends on
inputs() {
	{
		cat "$1.sum" "$here/features-in.sh" "$repo/images/pin.env" "$repo/images/tools/Dockerfile"
		for f in system.env features.lock; do [ ! -f "$here/$system/$f" ] || cat "$here/$system/$f"; done
		tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - -C "$features/$2" .
	} | sha256sum | cut -c1-64
}
# sum FILE: its hash in FILE.sum, made again when the file is newer
sum() { [ "$1.sum" -nt "$1" ] || sha256sum <"$1" >"$1.sum"; }

# root SELECTION: make its reference root, from that of the selection without
# the last feature. Sets $r.
root() {
	local last=${1##*+} below=$base want
	if [ "$1" != "$last" ]; then root "${1%+*}"; below=$r; fi
	r="$w/$1.root.tar"
	want=$(inputs "$below" "$last")
	if [ "$(cat "$r.inputs" 2>/dev/null)" != "$want" ]; then
		log "$system: $1"
		rm -rf "$w/in" && mkdir -p "$w/in"
		cp -R "$features/$last" "$w/in/$last"
		"$repo/images/tools/container.sh" arm64 "$here/features-in.sh" "$system" "$below" "$w/in/$last" "$r"
		sum "$r"
		echo "$want" >"$r.inputs"
	fi
}
# layer NAME NN MODE ID UPPER.tar LOWER.tar [LAYER.tar...]: NAME.tar with layers.py, and
# NAME.erofs from it, when an input has changed.
layer() {
	local name=$1 number=$2 f want
	shift 2
	want=$({ cat "$here/layers.py"; echo "$number $* $z"; shift 2; for f; do sum "$f"; cat "$f.sum"; done; } | sha256sum | cut -c1-64)
	[ "$(cat "$w/$name.inputs" 2>/dev/null)" != "$want" ] || [ ! -f "$w/$name.erofs" ] || return 0
	python3 -I "$here/layers.py" "$1" "$number" "$2" "$3" "$w/$name.tar" "${@:4}"
	layer_erofs "$name" "$number"
	echo "$want" >"$w/$name.inputs"
}
z="-z${KW_EROFS_COMPRESS:-zstd,level=15} ${KW_EROFS_OPTS:--C131072 -Efragments}"
layer_erofs() { # layer_erofs NAME NN
	local id
	id=$(sha256sum <"$w/$1.tar" | cut -c1-32)
	rm -f "$w/$1.erofs"
	# shellcheck disable=SC2086 # options
	"$PODOS_WORK/kwroot/unkernel/vendor/toolchain/erofs-utils/bin/mkfs.erofs" --quiet --tar=f -L "kwlayer-$2" \
		-U "${id:0:8}-${id:8:4}-4${id:13:3}-8${id:17:3}-${id:20:12}" -T "$SOURCE_DATE_EPOCH" --mkfs-time --preserve-mtime \
		$z "$w/$1.erofs" "$w/$1.tar"
	log "$system: $1.erofs, $(($(stat -c %s "$w/$1.erofs") >> 10)) KiB"
}

sum "$base"
for s in "$@"; do
	all=$(sorted "$s")
	id="$system-${all//+/_}"
	layers=() names=()
	for f in ${all//+/ }; do
		# The layer of a feature is the same in each selection: it is what the
		# feature adds to a system that has only what it needs.
		own=$(sorted "$f") under=$base
		root "$own"; upper=$r
		[ "$own" = "$f" ] || { root "${own%+*}"; under=$r; }
		layer "$system-$f" "$(field "$f" layer)" new "$system-$f" "$upper" "$under"
		layers+=("$w/$system-$f.tar") names+=("$system-$f")
	done
	root "$all"
	layer "$id.select" 99 rest "$system-$all" "$r" "$base" "${layers[@]}"
	log "$system: $all: the mounted files against the reference"
	"$repo/images/systems/layers-mount.sh" "$r" "$w" "$id.select" "${names[@]}" "$base"
	python3 -I - "$w" "$system" "$all" "$id" "$(cut -c1-64 "$base.sum")" "${names[@]}" "$id.select" <<'PY'
import hashlib, json, os, sys
w, system, name, file, base, *layers = sys.argv[1:]
def about(n):
    path = f"{w}/{n}.erofs"
    with open(path, "rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    return {"name": n, "sha256": digest, "size": os.stat(path).st_size}
json.dump({"schema": "podos-selection-1", "system": system, "base": base, "features": name.split("+"),
           "layers": [about(n) for n in layers]}, open(f"{w}/{file}.json", "w"), indent=1)
PY
	boot="$here/$system/boot-files.arm64"
	[ "$system" != debian ] || boot="$repo/images/web/boot-files.arm64"
	python3 -I "$here/layer-sizes.py" "$w/$id.json" "$boot" >"$w/$id.sizes.tsv"
done
