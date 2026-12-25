#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The copies that podos keeps of files which a third party can delete. scripts/pins.py
# names the files, in sets. Each set has one prerelease packages-SET-ID, and ID is a
# hash of its content: the release is renewed when a file of the set changes, and only
# then. kernels/kept/SET.list has one line for each copy: "KEY TAG/ASSET [SHA256]". KEY
# is the SHA-256 of the file, or a commit of git (then the asset is a tar of a bare
# repository with this commit alone, and the third word is the SHA-256 of the tar).
# fetch() and fetch_commit() of kernels/lib.sh take a copy when the first source does
# not give the right bytes.
#
#   kernels/kept.sh check [SET...]     each set has a copy of each of its files, and of
#                                      no other (no network)
#   kernels/kept.sh fetch SET [REGEX]  get the files of SET into the cache, before a
#                                      build; REGEX chooses them by their URL
#   kernels/kept.sh put SET OUT        when no release has the files of SET: put all of
#                                      them into OUT, the tag into OUT/tag, and write
#                                      SET.list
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
usage() { echo "usage: $0 check [SET...] | fetch SET [REGEX] | put SET OUT | get SET | unused" >&2; exit 64; }
case "$mode:$#" in check:* | fetch:[12] | put:2 | get:1 | unused:0) ;; *) usage ;; esac
work="${PODOS_WORK:-$repo/.work/kept}"
. "$repo/kernels/lib.sh"
lists="${KEPT_DIR:-$kernels_dir/kept}"
pins="${KEPT_PINS:-$repo/scripts/pins.py}"

if [ "$mode" = unused ]; then
	git -C "$repo" fetch -q --tags origin '+refs/heads/*:refs/remotes/origin/*' '+refs/pull/*/head:refs/podos-pull/*'
	mapfile -t refs < <(git -C "$repo" for-each-ref --format='%(refname)' refs/tags refs/remotes/origin refs/podos-pull | grep -v '/HEAD$')
	gh api --paginate "repos/PodUtils/podos/releases?per_page=100" --jq '.[] | select(.tag_name | startswith("packages-")) | .tag_name' |
		while read -r tag; do
			n=0 one=''
			for r in "${refs[@]}"; do
				# The tag of the release itself is no user of it.
				[ "$r" != "refs/tags/$tag" ] || continue
				if git -C "$repo" grep -qF "$tag/" "$r" -- kernels/kept.list 'kernels/kept/*.list' 'images/*kept.env' 'vm/*kept.env' 2>/dev/null; then n=$((n + 1)) one="$r"; fi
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
	bad=0 sets=("$@")
	[ $# -gt 0 ] || read -ra sets < <(python3 -I "$pins" --sets)
	for set in "${sets[@]}"; do
		all=$(rows "$set")
		tag="packages-$set-$(python3 -I "$pins" --id "$set")"
		# The key, and the checksum of a tar for a commit.
		want=$(awk '{ print $1, $2 ~ /git$/ ? "tar" : "file" }' <<<"$all" | LC_ALL=C sort)
		got=$(awk -v t="$tag/" 'index($2, t) == 1 && (length($1) == 64 || length($3) == 64) { print $1, $3 == "" ? "file" : "tar" }' "$lists/$set.list" 2>/dev/null | LC_ALL=C sort)
		[ "$want" = "$got" ] || { echo "kept.sh: $set: kernels/kept/$set.list is not the release of these pins: dispatch locks.yml for the set $set (docs/maintenance.md)" >&2; bad=1; }
	done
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
	set="$1" out="$2" list="$lists/$1.list"
	all=$(rows "$set")
	tag="packages-$set-$(python3 -I "$pins" --id "$set")"
	# A release is whole or it does not exist: its first file stands for all.
	one=$(awk -v t="$tag/" 'index($2, t) == 1 { print $2; exit }' "$list" 2>/dev/null || true)
	if [ -n "$one" ] && "$0" check "$set" 2>/dev/null &&
		curl -qfsSIL --retry 3 -o /dev/null "${KEPT_BASE:-https://github.com/PodUtils/podos/releases/download}/$one"; then
		log "$tag has all files of the set"
		exit 0
	fi
	mkdir -p "$out" "$work" "$lists"
	: >"$work.lines"
	while read -r key kind licence path url ref; do
		if [ "$kind" != "${kind%git}" ]; then
			fetch_commit "$work/git/$key" "$url" "$key" "$ref"
			name="git-$(basename "$path")-${key:0:12}.tar"
			tar --format=ustar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -C "$work/git/$key" -cf "$out/$name" .
			rm -rf "${work:?}/git/$key"
			sum=" $(sha256sum <"$out/$name" | cut -c1-64)"
		else
			# GitHub changes other characters of a name to a dot.
			name="${key:0:12}-$(basename "${url%%\?*}" | tr -c 'A-Za-z0-9._\n-' _)" sum=
			f=$(fetch "$url" "$key")
			mv "$f" "$out/$name"
		fi
		[ "$(stat -c %s "$out/$name")" -lt 2147483648 ] || die "$name: a release takes less than 2 GiB for one file"
		echo "$key $tag/$name$sum" >>"$work.lines"
		printf '%s\t%s\t%s\t%s\n' "$name" "$kind" "${licence//_/ }" "$url" >>"$out/sources.txt"
	done <<<"$all"
	echo "$tag" >"$out/tag"
	mv "$work.lines" "$list"
	log "$tag: $(wc -l <"$list") files, $(du -sm "$out" | cut -f1) MiB"
	;;
esac
