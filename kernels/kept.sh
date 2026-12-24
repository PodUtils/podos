#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The copies that podos keeps of files which a third party can delete. scripts/pins.py
# names the files, in sets. Each set has one prerelease packages-SET-ID, and ID is a
# hash of its content: the release is renewed when a file of the set changes, and only
# then. kernels/kept.list has one line for each copy: "KEY TAG/ASSET [SHA256]". KEY is
# the SHA-256 of the file, or a commit of git (then the asset is a tar of a bare
# repository with this commit alone, and the third word is the SHA-256 of the tar).
# fetch() and fetch_commit() of kernels/lib.sh take a copy when the first source does
# not give the right bytes.
#
#   kernels/kept.sh check [SET...]     each file of the sets has a copy (no network)
#   kernels/kept.sh fetch SET [REGEX]  get the files of SET into the cache, before a
#                                      build; REGEX chooses them by their URL
#   kernels/kept.sh put SET OUT        when the copies are not those of the set: put all
#                                      files of the release packages-SET-ID into OUT,
#                                      its tag into OUT/tag, and write kept.list
#   kernels/kept.sh same OUT TAG       OUT has the assets of TAG that kept.list names,
#                                      with the right SHA-256, and no other file
#   kernels/kept.sh get SET            fetch each copy, and nothing else, and
#                                      compare its checksum
#   kernels/kept.sh unused             the releases packages-* that no tag, no branch
#                                      and no pull request of podos names (needs gh)
#
# locks.yml makes the releases. Exit codes: 0 done, 1 a file or a copy is missing,
# 2 a checksum is wrong, 64 usage.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:-}"
[ $# = 0 ] || shift
usage() { echo "usage: $0 check [SET...] | fetch SET [REGEX] | put SET OUT | same OUT TAG | get SET | unused" >&2; exit 64; }
case "$mode:$#" in check:* | fetch:[12] | put:2 | same:2 | get:1 | unused:0) ;; *) usage ;; esac
work="${PODOS_WORK:-$repo/.work/kept}"
. "$repo/kernels/lib.sh"
index="${KEPT_LIST:-$kernels_dir/kept.list}"
pins="${KEPT_PINS:-$repo/scripts/pins.py}"

if [ "$mode" = same ]; then
	out="$1" tag="$2"
	awk -v t="$tag/" 'index($2, t) == 1 { print ($3 == "" ? $1 : $3) "  " substr($2, length(t) + 1) }' "$index" >"$out.sums"
	[ -s "$out.sums" ] || die "$index names no asset of $tag"
	(cd "$out" && sha256sum -c --quiet -) <"$out.sums" || die "$out is not what $index names" 2
	# What is signed and published is what the list names, and nothing else.
	more=$(find "$out" -mindepth 1 -printf '%P\n' | grep -vxF -e tag -e sources.txt -f <(sed 's/^[0-9a-f]*  //' "$out.sums") || true)
	[ -z "$more" ] || die "$out has files that $index does not name: $(tr '\n' ' ' <<<"$more")" 2
	log "$(wc -l <"$out.sums") files of $tag are right"
	rm "$out.sums"
	exit 0
fi

if [ "$mode" = unused ]; then
	git -C "$repo" fetch -q --tags origin '+refs/heads/*:refs/remotes/origin/*' '+refs/pull/*/head:refs/podos-pull/*'
	mapfile -t refs < <(git -C "$repo" for-each-ref --format='%(refname)' refs/tags refs/remotes/origin refs/podos-pull | grep -v '/HEAD$')
	gh api --paginate "repos/PodUtils/podos/releases?per_page=100" --jq '.[] | select(.tag_name | startswith("packages-")) | .tag_name' |
		while read -r tag; do
			n=0 one=''
			for r in "${refs[@]}"; do
				# The tag of the release itself is no user of it.
				[ "$r" != "refs/tags/$tag" ] || continue
				if git -C "$repo" grep -qF "$tag/" "$r" -- kernels/kept.list 'images/*kept.env' 'vm/*kept.env' 2>/dev/null; then n=$((n + 1)) one="$r"; fi
			done
			if [ "$n" = 0 ]; then echo "$tag: unused"; else echo "$tag: named by $n, for example ${one#refs/}"; fi
		done
	git -C "$repo" for-each-ref --format='delete %(refname)' refs/podos-pull | git -C "$repo" update-ref --stdin
	exit 0
fi

# rows SET...: "KEY KIND LICENCE PATH URL [REF]" of the files that podos can copy.
rows() { python3 -I "$pins" "$@" | awk '$3 != "own" && $4 != "NO-COPY" { sub(/^[^ ]+ /, ""); print }'; }

case "$mode" in
check)
	bad=0
	all=$(rows "$@")
	while read -r key _ _ path url _; do
		kept "$key" >/dev/null || { echo "kept.sh: podos keeps no copy of $url ($path)" >&2; bad=1; }
	done <<<"$all"
	exit "$bad"
	;;
fetch)
	all=$(rows "$1")
	pids=() bad=0
	while read -r key kind _ _ url _; do
		[[ $kind = file && $url =~ ${2:-.} ]] || continue
		fetch "$url" "$key" >/dev/null &
		pids+=($!)
		while [ "$(jobs -rp | wc -l)" -ge 6 ]; do sleep 0.2; done
	done <<<"$all"
	for p in "${pids[@]}"; do wait "$p" || bad=1; done
	[ "$bad" = 0 ] || die "a file of the set $1 is missing"
	log "${#pids[@]} files of the set $1 are in the cache"
	;;
get)
	all=$(rows "$1")
	while read -r key kind _ path url ref; do
		if [ "$kind" != "${kind%git}" ]; then
			PODOS_KEPT_ONLY=1 fetch_commit "$work/get/$key" "$url" "$key" "$ref"
		else
			PODOS_KEPT_ONLY=1 PODOS_DL="$work/get" fetch "$url" "$key" >/dev/null
		fi
		rm -rf "${work:?}/get" "${work:?}/dl"
		echo "kept: $path: the copy is right"
	done <<<"$all"
	;;
put)
	set="$1" out="$2"
	all=$(rows "$set")
	tag="packages-$set-$(python3 -I "$pins" --id "$set")"
	if [ "$(awk -v t="$tag/" 'index($2, t) == 1' "$index" | wc -l)" = "$(wc -l <<<"$all")" ]; then
		log "$tag has all files of the set"
		exit 0
	fi
	mkdir -p "$out"
	mkdir -p "$work"
	: >"$work.lines"
	while read -r key kind licence path url ref; do
		if [ "$kind" != "${kind%git}" ]; then
			fetch_commit "$work/git/$key" "$url" "$key" "$ref"
			name="git-$path-${key:0:12}.tar"
			tar --format=ustar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -C "$work/git/$key" -cf "$out/$name" .
			rm -rf "${work:?}/git/$key"
			sum=" $(sha256sum <"$out/$name" | cut -c1-64)"
		else
			# GitHub changes other characters of a name to a dot.
			name="${key:0:12}-$(basename "${url%%\?*}" | tr -c 'A-Za-z0-9._\n-' _)" sum=
			mv "$(fetch "$url" "$key")" "$out/$name"
		fi
		[ "$(stat -c %s "$out/$name")" -lt 2147483648 ] || die "$name: a release takes less than 2 GiB for one file"
		echo "$key $tag/$name$sum" >>"$work.lines"
		printf '%s\t%s\t%s\t%s\n' "$name" "$kind" "${licence//_/ }" "$url" >>"$out/sources.txt"
	done <<<"$all"
	echo "$tag" >"$out/tag"
	# The new line of a key takes the place of its old one, and a file that left the
	# set loses its line.
	{ awk -v s=" packages-$set-" 'NR == FNR { new[$1]; next } !($1 in new) && !index($0, s)' "$work.lines" "$index"; cat "$work.lines"; } >"$index.new"
	mv "$index.new" "$index"
	rm "$work.lines"
	;;
esac
