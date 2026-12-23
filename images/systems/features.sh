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
# Output in $PODOS_WORK/systems/SYSTEM/layers: NAME.erofs (label kwlayer-NN)
# and SELECTION.json, which names the layers with their SHA-256 in order.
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
if [ -f "$here/$system/system.env" ]; then . "$here/$system/system.env"; fi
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
	for f in $seen; do n=$(field "$f" layer); [ -n "$n" ] || die "$f has no number (layer in feature.json)"; echo "$n $f"; done | sort -n | cut -d' ' -f2 | paste -sd+ -
}
# inputs PARENT.tar FEATURE: what the root of a feature depends on
inputs() { { sha256sum <"$1"; cat "$here/features-in.sh"; (cd "$features/$2" && find . -type f | LC_ALL=C sort | xargs sha256sum); } | sha256sum | cut -c1-64; }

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
		cp -r "$features/$last" "$w/in/$last"
		"$repo/images/tools/container.sh" arm64 "$here/features-in.sh" "$system" "$below" "$w/in/$last" "$r"
		echo "$want" >"$r.inputs"
	fi
}
layer_erofs() { # layer_erofs NAME NN
	local id
	id=$(sha256sum <"$w/$1.tar" | cut -c1-32)
	"$PODOS_WORK/kwroot/unkernel/vendor/toolchain/erofs-utils/bin/mkfs.erofs" --quiet --tar=f -L "kwlayer-$2" \
		-U "${id:0:8}-${id:8:4}-4${id:13:3}-8${id:17:3}-${id:20:12}" -T "$SOURCE_DATE_EPOCH" --mkfs-time --preserve-mtime \
		"-z${KW_EROFS_COMPRESS:-zstd,level=15}" ${KW_EROFS_OPTS:--C131072 -Efragments} "$w/$1.erofs" "$w/$1.tar"
	log "$system: $1.erofs, $(($(stat -c %s "$w/$1.erofs") >> 10)) KiB"
}

for s in "$@"; do
	all=$(sorted "$s")
	layers=() names=()
	for f in ${all//+/ }; do
		# The layer of a feature is the same in each selection: it is what the
		# feature adds to a system that has only what it needs.
		own=$(sorted "$f") under=$base
		root "$own"; upper=$r
		[ "$own" = "$f" ] || { root "${own%+*}"; under=$r; }
		if [ "$upper" -nt "$w/$f.erofs" ] || [ ! -f "$w/$f.erofs" ]; then
			python3 -I "$here/layers.py" new "$(field "$f" layer)" "$system-$f" "$upper" "$w/$f.tar" "$under"
			layer_erofs "$f" "$(field "$f" layer)"
		fi
		layers+=("$w/$f.tar") names+=("$f")
	done
	root "$all"
	python3 -I "$here/layers.py" rest 99 "$system-$all" "$r" "$w/$all.select.tar" "$base" "${layers[@]}"
	layer_erofs "$all.select" 99
	python3 -I - "$w" "$system" "$all" "${names[@]}" "$all.select" <<'PY'
import hashlib, json, os, sys
w, system, name, *layers = sys.argv[1:]
def about(n):
    b = open(f"{w}/{n}.erofs", "rb").read()
    return {"name": n, "sha256": hashlib.sha256(b).hexdigest(), "size": len(b)}
json.dump({"schema": "podos-selection-1", "system": system, "features": name.split("+"),
           "layers": [about(n) for n in layers]}, open(f"{w}/{name}.json", "w"), indent=1)
PY
done
