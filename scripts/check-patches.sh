#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Find each podos patch that upstream has now (GitHub #80). For each pinned
# tree with patches, try each patch in reverse on the files of upstream, at
# the pinned version and at the newest one. A patch that goes off in reverse
# is in upstream already. A build does not tell this: such a patch can still
# apply forward, one more time.
#
#   scripts/check-patches.sh [NAME]...
#
# NAME is qemu, linux, lkl, passt, unkernel, unkernel-linux or pahole
# (default: all). The script fetches only the pinned and the newest version
# (git, no history). The newest version is the last tag with no -rc, or the
# head of the default branch for a tree that podos pins by commit. The
# patches go in reverse from the last one to the first, so that a patch under
# a later one is found too. Upstream can have the same change in other words:
# for a tree with tags, a patch with the subject of a commit between the two
# versions is a note too. A change with another text and another subject is
# not found: read upstream for those.
# Exit codes: 0 no patch is in the pinned version (one in the newest version
# is a note), 1 a patch is in the pinned version, 2 no patch is in a pinned
# version, but a version was not checked (for example a fetch failed: this
# says nothing about the patches), 64 usage.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
upstream=0 unchecked=0
LINUX_REPO=https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git
PAHOLE_REPO=https://git.kernel.org/pub/scm/devel/pahole/pahole.git

# skip NAME TEXT: a version that the script could not check.
skip() {
	echo "check-patches: $1: NOT CHECKED: $2" >&2
	unchecked=1
}

# net CMD...: a server can fail for a short time. Three tries.
net() {
	local try
	for try in 1 2; do
		"$@" 2>"$work/err" && return 0
		sleep $((try * 10))
	done
	"$@" 2>"$work/err"
}

# try DIR PATCH [-R]: would PATCH apply to DIR? Only git reads a binary diff.
try() {
	if grep -q '^GIT binary patch' "$2"; then
		(cd "$1" && GIT_CEILING_DIRECTORIES=$work git apply --check ${3:+--reverse} "$2") >/dev/null 2>&1
	else
		patch -d "$1" -p1 --dry-run --force --silent ${3:+--reverse} <"$2" >/dev/null 2>&1
	fi
}

# undo DIR PATCH: apply PATCH in reverse, after try found that it goes.
undo() {
	if grep -q '^GIT binary patch' "$2"; then
		(cd "$1" && GIT_CEILING_DIRECTORIES=$work git apply --reverse "$2")
	else
		patch -d "$1" -p1 --force --silent --no-backup-if-mismatch --reverse <"$2" >/dev/null
	fi
}

# check NAME REPO REF KIND PATCH...: KIND is pinned or newest. The patches are
# in the order in which the build applies them.
check() {
	local name=$1 repo=$2 ref=$3 kind=$4 g t p i had=0 again
	shift 4
	local -a list=("$@")
	g=$work/git t=$work/tree
	rm -rf "$g" "$t" && mkdir -p "$t"
	git init -q --bare "$g"
	# A server with no filter (git.kernel.org) sends the whole tree.
	if ! net git -C "$g" fetch -q --depth 1 --filter=blob:none "$repo" "$ref"; then
		skip "$name" "cannot fetch $ref of $repo: $(tail -n 1 "$work/err")"
		return
	fi
	git -C "$g" config remote.origin.url "$repo"
	git -C "$g" config remote.origin.promisor true
	git -C "$g" config remote.origin.partialclonefilter blob:none
	# The files that the patches name, of those that this version has.
	sed -n -E 's#^(---|\+\+\+) [ab]/([^[:space:]]+).*#\2#p; s#^diff --git a/([^ ]+) b/.*#\1#p' "$@" | sort -u >"$work/names"
	git -C "$g" ls-tree -r --name-only FETCH_HEAD | sort | comm -12 - "$work/names" >"$work/have"
	if [ ! -s "$work/have" ]; then
		skip "$name" "$ref has no file of the patches"
		return
	fi
	if ! net git -C "$g" --work-tree="$t" checkout -q -f FETCH_HEAD --pathspec-from-file="$work/have"; then
		skip "$name" "cannot read the files of $ref: $(tail -n 1 "$work/err")"
		return
	fi
	for ((i = ${#list[@]} - 1; i >= 0; i--)); do
		p=${list[i]}
		# A file with no change applies both ways.
		if ! grep -q -e '^@@ ' -e '^GIT binary patch' "$p"; then
			skip "$name" "${p#"$root"/} has no change"
			continue
		fi
		try "$t" "$p" -R || continue
		had=$((had + 1))
		again=
		! try "$t" "$p" || again=" (it still applies: a build does not tell)"
		echo "check-patches: $name: $kind $ref has ${p#"$root"/}: drop it$again"
		undo "$t" "$p"
		[ "$kind" = newest ] || upstream=1
	done
	echo "patches: $name: $kind $ref: ${#list[@]} patches on $(wc -l <"$work/have") files, $had in upstream"
}

# plain: lower case, letters and digits only, one line for each line.
plain() { tr 'A-Z' 'a-z' | tr -cs 'a-z0-9\n' ' ' | sed 's/^ //; s/ $//'; }
# subject PATCH: its subject, plain.
subject() {
	awk '/^Subject:/ { on = 1; sub(/^Subject: */, ""); t = $0; next }
		on && /^[ \t]/ { t = t $0; next } on { exit } END { print t }' "$1" | sed 's/^\[[^]]*\] *//' | plain
}

# subjects NAME REPO TAG NEW PATCH...: the commits after TAG up to NEW.
subjects() {
	local name=$1 repo=$2 tag=$3 new=$4 g=$work/log p t c
	shift 4
	rm -rf "$g" && git init -q --bare "$g"
	if ! net git -C "$g" fetch -q --filter=tree:0 --shallow-exclude="refs/tags/$tag" "$repo" "refs/tags/$new"; then
		skip "$name" "no log from $tag to $new: $(tail -n 1 "$work/err")"
		return
	fi
	git -C "$g" log --no-merges --format=%h FETCH_HEAD >"$work/ids"
	git -C "$g" log --no-merges --format=%s FETCH_HEAD | plain | paste -d ' ' "$work/ids" - >"$work/subjects"
	for p in "$@"; do
		t=$(subject "$p")
		[ -n "$t" ] || continue
		c=$(awk -v t="$t" '{ h = $1; sub(/^[^ ]* /, "") } $0 == t { print h; exit }' "$work/subjects")
		[ -z "$c" ] || echo "check-patches: $name: newest $new has a commit with the subject of ${p#"$root"/}: $c. Read it"
	done
}

# tagged NAME REPO TAG GLOB PATCH...
tagged() {
	local name=$1 repo=$2 tag=$3 glob=$4 new
	shift 4
	check "$name" "$repo" "refs/tags/$tag" pinned "$@"
	if ! net git ls-remote --tags --refs "$repo" "refs/tags/$glob" >"$work/tags"; then
		skip "$name" "no list of the tags of $repo: $(tail -n 1 "$work/err")"
		return
	fi
	new=$(sed 's#.*refs/tags/##' "$work/tags" | grep -v -e -rc | sort -V | tail -n 1) || new=
	[ -n "$new" ] || { skip "$name" "no tag $glob in $repo"; return; }
	[ "$new" != "$tag" ] || return 0
	check "$name" "$repo" "refs/tags/$new" newest "$@"
	subjects "$name" "$repo" "$tag" "$new" "$@"
}

# by_commit NAME REPO COMMIT PATCH...
by_commit() {
	local name=$1 repo=$2 commit=$3
	shift 3
	check "$name" "$repo" "$commit" pinned "$@"
	check "$name" "$repo" HEAD newest "$@"
}

set_qemu() {
	local v
	. hypervisors/qemu/pin.env
	tagged qemu "$PKG_SOURCE_REPO" "$PKG_SOURCE_REF" 'v*' "$root"/hypervisors/qemu/patches/*.patch
	# A variant goes on top of the patches of all builds.
	for v in hypervisors/qemu/variants/*/; do
		v=${v%/}
		tagged "qemu-${v##*/}" "$PKG_SOURCE_REPO" "$PKG_SOURCE_REF" 'v*' \
			"$root"/hypervisors/qemu/patches/*.patch "$root/$v"/*.patch
	done
}

set_linux() {
	local src t p
	local -a list
	for src in $(sed -n 's/^SRC_NAME=//p' kernels/linux/targets/*.env | sort -u); do
		# The targets of a tree share most patches: one run for all of them,
		# in the order of the longest series.
		for t in $(grep -l "^SRC_NAME=$src\$" kernels/linux/targets/*.env); do
			# shellcheck disable=SC1090
			(. "$t" && set -f && set -- ${PATCHES:-} && echo "$# $*")
		done | sort -k1,1nr | cut -d' ' -f2- | tr ' ' '\n' | awk 'NF && !seen[$0]++' >"$work/series"
		list=()
		while read -r p; do list+=("$root/kernels/linux/patches/$p"); done <"$work/series"
		[ "${#list[@]}" = 0 ] || tagged "$src" "$LINUX_REPO" "v${src#linux-}" 'v[0-9]*' "${list[@]}"
	done
}

# LKL is a port of lkl/linux to a release of kernel.org: later commits of
# lkl/linux are not in it.
set_lkl() {
	local new tag
	. kernels/lkl/pin.env
	tag=${LKL_SRC_URL##*/linux-}
	tagged lkl "$LINUX_REPO" "v${tag%.tar.xz}" 'v[0-9]*' "$root"/kernels/lkl/patches/*.patch
	if ! net git ls-remote https://github.com/lkl/linux.git HEAD >"$work/head"; then
		skip lkl "no HEAD of lkl/linux: $(tail -n 1 "$work/err")"
		return
	fi
	new=$(cut -f1 "$work/head")
	[ "$new" = "$LKL_COMMIT" ] || echo "check-patches: lkl: lkl/linux is at $new, and patches/0001 ports $LKL_COMMIT: read the commits between them"
}
set_passt() { . vm/passt/pin.env; by_commit passt "$PASST_REPO" "$PASST_COMMIT" "$root"/vm/passt/patches/*.patch; }
set_unkernel() { . kernels/unkernel/pin.env; by_commit unkernel "$UNKERNEL_REPO" "$UNKERNEL_COMMIT" "$root"/kernels/unkernel/patches/unkernel/*.patch; }

# The Linux patches of the unkernel bundle go on the kernel tree of upstream's
# build, which sources.list names.
set_unkernel_linux() {
	local commit
	commit=$(awk '$2 == "git" && $4 == "linux" { print $1 }' kernels/unkernel/sources.list)
	[ -n "$commit" ] || { skip unkernel-linux "sources.list names no linux commit"; return; }
	by_commit unkernel-linux "$LINUX_REPO" "$commit" "$root"/kernels/unkernel/patches/linux/*.patch
}

set_pahole() {
	. kernels/toolchain.env
	tagged pahole "$PAHOLE_REPO" "v$PAHOLE_VERSION" 'v*' "$root"/kernels/patches/pahole/*.patch
}

[ $# -gt 0 ] || set -- qemu linux lkl passt unkernel unkernel-linux pahole
for name in "$@"; do
	case $name in
	qemu | linux | lkl | passt | unkernel | pahole) "set_$name" ;;
	unkernel-linux) set_unkernel_linux ;;
	*) echo "usage: $0 [qemu|linux|lkl|passt|unkernel|unkernel-linux|pahole]..." >&2; exit 64 ;;
	esac
done
[ "$upstream" = 0 ] || exit 1
[ "$unchecked" = 0 ] || exit 2
