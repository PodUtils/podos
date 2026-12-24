#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The copies that podos keeps of files which a third party can delete. Each is an
# asset of a prerelease packages-DATE-SHA. kernels/kept.list has one line for
# each: "KEY TAG/ASSET [SHA256]". KEY is the SHA-256 of the file, or a commit of
# git (then the asset is a tar of a bare repository with this commit alone, and
# the third word is the SHA-256 of the tar). fetch() and fetch_commit() of
# kernels/lib.sh take a copy when the first source does not give the right bytes.
#
#   kernels/kept.sh put LIST OUT TAG   put each file of LIST that has no copy into
#                                      OUT, for the release TAG, and add its line
#   kernels/kept.sh check LIST         each file of LIST has a copy with a SHA-256
#                                      (no network)
#   kernels/kept.sh same OUT TAG       OUT has each asset of TAG that kept.list names,
#                                      with the right SHA-256, before it is published
#   kernels/kept.sh get LIST           fetch each copy, and nothing else, and
#                                      compare its checksum
#
# A LIST (kernels/unkernel/sources.list) has lines "KEY KIND LICENCE PATH URL [REF]".
# LICENCE is an SPDX expression with _ for a space, or a word that kept-notes.sh
# explains. Put no file here whose licence forbids a copy. KIND is `file` or `git`.
# `source` and `source-git` are the source code of a file whose licence asks for it,
# which no build takes. locks.yml makes the release.
# Exit codes: 0 done, 1 a file or a copy is missing, 2 a checksum is wrong, 64 usage.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:-}" list="${2:-}" out="${3:-}" tag="${4:-}"
case "$mode:$#" in put:4 | check:2 | get:2 | same:3) ;; *) echo "usage: $0 put LIST OUT TAG | check LIST | get LIST | same OUT TAG" >&2; exit 64 ;; esac
work="${PODOS_WORK:-$repo/.work/kept}"
. "$repo/kernels/lib.sh"
index="${KEPT_LIST:-$kernels_dir/kept.list}"
if [ "$mode" = same ]; then
	awk -v t="$3/" 'index($2, t) == 1 { print ($3 == "" ? $1 : $3) "  " substr($2, length(t) + 1) }' "$index" >"$2.sums"
	[ -s "$2.sums" ] || die "$index names no asset of $3"
	(cd "$2" && sha256sum -c --quiet -) <"$2.sums" || die "$2 is not what $index names" 2
	# What is signed and published is what the list names, and nothing else.
	more=$(find "$2" -mindepth 1 -printf '%P\n' | grep -vxF -e tag -e sources.txt -f <(sed 's/^[0-9a-f]*  //' "$2.sums") || true)
	[ -z "$more" ] || die "$2 has files that $index does not name: $(tr '\n' ' ' <<<"$more")" 2
	log "$(wc -l <"$2.sums") files of $3 are right"
	rm "$2.sums"
	exit 0
fi
[ -f "$list" ] || { echo "kept.sh: no $list" >&2; exit 64; }
bad=0
[ "$mode" != put ] || mkdir -p "$out"
while read -r key kind licence path url ref; do
	case "$key" in '' | '#'*) continue ;; esac
	case "$mode" in
	check)
		kept "$key" >/dev/null || { echo "kept.sh: podos keeps no copy of $url ($path)" >&2; bad=1; }
		;;
	get)
		if [ "$kind" != "${kind%git}" ]; then
			PODOS_KEPT_ONLY=1 fetch_commit "$work/get/$key" "$url" "$key" "${ref:-refs/heads/pin}"
			rm -rf "${work:?}/get/$key"
		else
			PODOS_KEPT_ONLY=1 PODOS_DL="$work/get" fetch "$url" "$key" >/dev/null
		fi
		rm -rf "${work:?}/get" "${work:?}/dl"
		echo "kept: $path: the copy is right"
		;;
	put)
		! kept "$key" >/dev/null || continue
		if [ "$kind" != "${kind%git}" ]; then
			fetch_commit "$work/git/$key" "$url" "$key" "${ref:-refs/heads/pin}"
			name="git-$path-${key:0:12}.tar"
			tar --format=ustar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -C "$work/git/$key" -cf "$out/$name" .
			sum=$(sha256sum <"$out/$name" | cut -c1-64)
		else
			# GitHub changes other characters of a name to a dot.
			name="${key:0:12}-$(basename "${url%%\?*}" | tr -c 'A-Za-z0-9._\n-' _)"
			cp "$(PODOS_DL="$work/dl/${key:0:16}" fetch "$url" "$key")" "$out/$name"
			sum=
		fi
		[ "$(stat -c %s "$out/$name")" -lt 2147483648 ] || die "$name: a release takes less than 2 GiB for one file"
		echo "$key $tag/$name${sum:+ $sum}" >>"$index"
		printf '%s\t%s\t%s\t%s\n' "$name" "$kind" "${licence//_/ }" "$url" >>"$out/sources.txt"
		;;
	esac
done <"$list"
exit "$bad"
