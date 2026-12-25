#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build the unkernel bundle of podos: unkernel.wasm (Linux 7.3 on wasm64
# with the kwemu aarch64 CPU) and the arm64 distro images, from the pinned
# upstream commit (pin.env) plus the podos patch series (patches/).
#
#   kernels/unkernel/build.sh [all|source|fetch|toolchain|kernel|bundle|smoke|forms|sdk|dist|listed]
#   (default: all)
#
# Steps:
#   toolchain  fetch clang (LLVM release), Zig and Node (kernels/toolchain.env)
#   source     clone upstream at UNKERNEL_COMMIT; apply patches/unkernel
#              (git am) and add patches/linux to upstream's kernel series
#   fetch      every download of the build (sources.list), before it builds anything,
#              each from its own source or from the copy of podos (../kept.sh)
#   kernel     upstream kernel/build.sh all, with fragments/podos.config
#   bundle     the kernels, the data disk template and the bundle only: no
#              distro images (for work on the kernel)
#   smoke      boot the bundle with the Debian image under Node and check the
#              release, kwemu top-byte-ignore and the 9p lag (smoke/smoke.sh);
#              boot each form of the kernel (smoke/forms.sh); check that the
#              SDK of the series and the kernel fit together (smoke/sdk.mjs)
#   forms      the second part of smoke alone
#   sdk        the third part of smoke alone
#   dist       copy the artifacts to $OUT and write SHA256SUMS
#   listed     after a build: each file that it took is in sources.list
#
# Variables:
#   PODOS_WORK  work directory (default: .work/unkernel in the repository)
#   PODOS_DL    download cache (default: $PODOS_WORK/dl)
#   OUT         artifact directory (default: $PODOS_WORK/out)
#   JOBS        parallelism (default: nproc)
#
# Exit codes: 0 done, 1 a step or the smoke test failed, 2 a pin or a
# checksum is wrong, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${PODOS_WORK:-$repo/.work/unkernel}"
. "$here/../lib.sh"
. "$here/pin.env"
out="${OUT:-$work/out}"
tools="$work/tools"
src="$work/src"
export JOBS="${JOBS:-$(nproc)}"

step_toolchain() { ensure_tools "$tools"; }

# listed_git NAME: the bare repository of a git line of sources.list.
listed_git() {
	local key kind path url ref
	while read -r key kind _ path url ref; do
		[ "$kind:$path" = "git:$1" ] || continue
		fetch_commit "$work/git/$1" "$url" "$key" "${ref:-refs/heads/pin}"
		return
	done <"$here/sources.list"
	die "sources.list has no git source $1"
}

# Every download of the build, in its place, six at a time. A file that is gone
# stops the job here, not behind the build of the compiler.
step_fetch() {
	local key kind path url ref pids=() p bad=0
	grep -q "^LINUX_BASE=$(awk '$2 == "git" && $4 == "linux" { print $1 }' "$here/sources.list")$" "$src/kernel/build.sh" ||
		die "sources.list has another Linux than $src/kernel/build.sh" 2
	grep -q "^LLVM_COMMIT=$(awk '$2 == "git" && $4 == "llvm" { print $1 }' "$here/sources.list")$" "$src/kernel/build.sh" ||
		die "sources.list has another LLVM than $src/kernel/build.sh" 2
	log "fetch the files of sources.list"
	for p in "$LLVM_URL $LLVM_SHA256" "$ZIG_URL $ZIG_SHA256" "$NODE_URL $NODE_SHA256"; do
		fetch "${p% *}" "${p#* }" >/dev/null &
		pids+=($!)
	done
	while read -r key kind _ path url ref; do
		case "$kind" in
		git) listed_git "$path" & ;;
		file) fetch_one "$key" "$path" "$url" & ;;
		*) continue ;;
		esac
		pids+=($!)
		while [ "$(jobs -rp | wc -l)" -ge 6 ]; do sleep 0.2; done
	done < <(grep -v '^#' "$here/sources.list")
	for p in "${pids[@]}"; do wait "$p" || bad=1; done
	[ "$bad" = 0 ] || die "a file of the build is missing"
	log "all files are here"
}

fetch_one() { # fetch_one SHA256 PATH URL
	local f
	f=$(fetch "$3" "$1")
	mkdir -p "$(dirname "$src/vendor/$2")"
	ln -f "$f" "$src/vendor/$2" 2>/dev/null || cp "$f" "$src/vendor/$2"
}

# The git of the build takes the repositories of step_fetch in place of the URLs,
# and the build names each file that it takes.
use_sources() {
	local key kind path url ref n=0
	while read -r key kind _ path url ref; do
		[ "$kind" = git ] && [ -d "$work/git/$path" ] || continue
		export "GIT_CONFIG_KEY_$n=url.file://$work/git/$path.insteadOf" "GIT_CONFIG_VALUE_$n=$url"
		n=$((n + 1))
	done <"$here/sources.list"
	export GIT_CONFIG_COUNT="$n" KW_FETCH_LOG="$work/downloads.log"
}

# Each file that the build took is in sources.list.
step_listed() {
	local bad=0 sum path url
	[ -s "$work/downloads.log" ] || die "no $work/downloads.log: build first"
	while read -r sum path url; do
		grep -q "^$sum file [^ ]* $path " "$here/sources.list" && continue
		echo "build.sh: not in sources.list: $sum file $path $url" >&2
		bad=1
	done < <(LC_ALL=C sort -u "$work/downloads.log")
	return "$bad"
}

use_toolchain() {
	# Zig through a program that tries again after a known fault of it (T-219).
	local z="$tools/zig-retry" c="$here/tools/zig-retry.c"
	if [ ! -x "$z/zig" ] || [ "$c" -nt "$z/zig" ]; then
		mkdir -p "$z"
		"$tools/zig/zig" cc -target "$(uname -m)-linux-musl" -static -s -O2 -Wall -Werror -D_GNU_SOURCE \
			"-DZIG_REAL=\"$tools/zig/zig\"" -o "$z/zig.new" "$c"
		mv "$z/zig.new" "$z/zig"
	fi
	export PATH="$tools/llvm/bin:$z:$tools/node/bin:$PATH" ZIG="$z/zig"
	use_sources
}

git_podos() {
	git -C "$src" -c user.name=podos -c user.email=podos@localhost \
		-c commit.gpgsign=false "$@"
}

# The name of the branch of the series: a changed patch or pin gives a new
# branch.
series_id() { { echo "$UNKERNEL_COMMIT"; cat "$here"/patches/unkernel/*.patch "$here"/patches/linux/*.patch; } | sha256sum | cut -c1-12; }

step_source() {
	local p n ksrc="$src/vendor/src/linux-wasm-kernel" branch
	branch="podos-$(series_id)"
	if [ ! -d "$src/.git" ]; then
		log "clone $UNKERNEL_REPO at $UNKERNEL_COMMIT"
		rm -rf "$src.tmp" && mkdir -p "$src.tmp"
		git -C "$src.tmp" init -q
		git -C "$src.tmp" remote add origin "$UNKERNEL_REPO"
		listed_git unkernel
		git -C "$src.tmp" fetch -q --depth 1 "file://$work/git/unkernel" "$UNKERNEL_COMMIT"
		git -C "$src.tmp" checkout -q --detach FETCH_HEAD
		mv "$src.tmp" "$src"
	fi
	if [ "$(git -C "$src" symbolic-ref -q --short HEAD)" != "$branch" ]; then
		[ -z "$(git -C "$src" status --porcelain --untracked-files=no)" ] || die "$src has local changes"
		git -C "$src" cat-file -e "$UNKERNEL_COMMIT^{commit}" 2>/dev/null ||
			{ listed_git unkernel && git -C "$src" fetch -q --depth 1 "file://$work/git/unkernel" "$UNKERNEL_COMMIT"; } ||
			die "cannot fetch $UNKERNEL_COMMIT" 2
		# The branch gets its name when all patches are on it: a run that
		# failed in between starts again.
		rm -rf "$src/.git/rebase-apply"
		git_podos checkout -q -f --detach "$UNKERNEL_COMMIT" || die "$src does not have $UNKERNEL_COMMIT" 2
		for p in "$here"/patches/unkernel/*.patch; do
			[ -e "$p" ] || continue
			git_podos am -q --committer-date-is-author-date "$p" || die "patch does not apply: $p"
		done
		# The Linux patches join upstream's series, so upstream's own
		# kernel/build.sh applies them on its kernel tree (branch
		# kw-arm64-user) after its own patches.
		for p in "$here"/patches/linux/*.patch; do
			[ -e "$p" ] || continue
			n="podos-${p##*/}"
			cp "$p" "$src/kernel/patches/linux/$n"
			printf '%s\n' "$n" >>"$src/kernel/patches/linux/series"
		done
		git_podos add kernel/patches/linux
		git_podos commit -q -m "podos: add the podos Linux patches to the series" || true
		# A kernel tree of an older series: kernel/build.sh applies the
		# series again when its branch is absent.
		if [ -e "$ksrc/.git" ]; then
			git -C "$ksrc" checkout -q -f --detach
			git -C "$ksrc" clean -fdq arch/wasm/configs
			git -C "$ksrc" branch -D kw-arm64-user >/dev/null 2>&1 || true
		fi
		git_podos checkout -q -B "$branch"
	fi
	log "source: $(git -C "$src" rev-parse --short HEAD) on $UNKERNEL_COMMIT"
}

step_kernel() {
	use_toolchain
	cd "$src"
	./setup.sh --check
	export KW_EXTRA_FRAGS="$here/fragments/podos.config" KW_RELEASE=1
	log "kernel/build.sh all (JOBS=$JOBS)"
	KW_SMP=1 kernel/build.sh all
	bundle64
}

step_bundle() {
	use_toolchain
	cd "$src"
	./setup.sh --check
	export KW_EXTRA_FRAGS="$here/fragments/podos.config" KW_RELEASE=1
	log "kernel/build.sh kernel smp datadisk base (JOBS=$JOBS)"
	kernel/build.sh kernel
	kernel/build.sh smp
	kernel/build.sh datadisk
	KW_SMP=1 kernel/build.sh base
	bundle64
}

# The bundle with a 64-bit memory, for a guest of more than 4 GiB. The bundle
# of upstream has the 32-bit kernels, which are smaller and faster.
bundle64() {
	local b="$src/vendor/build"
	node "$src/kernel/tools/bundle.mjs" "$b/kernel/vmlinux" "$b/initramfs/base.cpio" -o "$b/bundle/unkernel64.wasm" \
		--datadisk "$b/disk/kwdata.kwsparse.gz" --smp "$b/kernel-smp/vmlinux"
}

step_smoke() {
	use_toolchain
	local b="$src/vendor/build"
	"$here/smoke/smoke.sh" "$src" "$b/bundle/unkernel.wasm" "$b/distro/debian.erofs" \
		"$tools/zig/zig" "$work" | tee "$work/smoke.txt"
	"$here/tools/zig-retry-test.sh" "$tools/zig/zig" cc -target "$(uname -m)-linux-musl" -static | tee -a "$work/smoke.txt"
	step_forms | tee -a "$work/smoke.txt"
	step_sdk | tee -a "$work/smoke.txt"
}

step_forms() {
	use_toolchain
	[ -f "$src/vendor/build/bundle/unkernel64.wasm" ] || bundle64 >&2
	"$here/smoke/forms.sh" "$src" "$src/vendor/build/bundle"
}

# The SDK of the series on its kernel, and the SDK of upstream at the pin,
# which knows no packs, on the same kernel. Then a snapshot of programs that
# stand still, which must not refuse it.
step_sdk() {
	use_toolchain
	local d="$work/smoke-sdk"
	rm -rf "${d:?}" && mkdir -p "$d/upstream"
	git -C "$src" archive "$UNKERNEL_COMMIT" js | tar -x -C "$d/upstream"
	"$ZIG" cc -target aarch64-linux-musl -static -O2 -Wall -Werror -o "$d/input" "$here/smoke/input.c"
	timeout 900 node "$here/smoke/sdk.mjs" "$src" "$src/vendor/build/bundle/unkernel.wasm" "$d/upstream" "$d/input"
	local cpus p
	for p in park park-events; do
		"$ZIG" cc -target aarch64-linux-musl -static -O2 -Wall -Werror -o "$d/$p" "$here/smoke/$p.c"
	done
	for cpus in 1 2; do
		echo "park: $cpus CPU"
		timeout 900 node "$here/smoke/park.mjs" "$src" "$src/vendor/build/bundle/unkernel.wasm" "$d/park" "$d/park-events" "$cpus"
	done
}

# The SDK that fits the kernel of this build: the sources of js/ with the
# patches of podos, and the tools for the data disk. The links to files of a
# build are left out. A tree has no commit id and no time of its own.
sdk_tar() {
	git -C "$src" archive --format=tar --mtime="@1767225600 +0000" --prefix=unkernel-sdk/ 'HEAD^{tree}' \
		js kernel/tools package.json LICENSE LICENSE-MIT THIRD-PARTY.md \
		':!js/unkernel.wasm' ':!js/virgl.wasm' ':!js/virgl.mjs' | gzip -9n
}

step_dist() {
	local b="$src/vendor/build" f
	rm -rf "$out" && mkdir -p "$out"
	cp "$b/bundle/unkernel.wasm" "$b/bundle/unkernel64.wasm" "$out/"
	for f in "$b"/distro/*.erofs "$b"/distro/*.id "$b"/distro/distros.json; do
		[ -e "$f" ] && cp "$f" "$out/"
	done
	[ -f "$out/alpine.erofs" ] && [ -f "$out/debian.erofs" ] ||
		die "the distro images are missing in $b/distro"
	sdk_tar >"$out/unkernel-sdk.tar.gz"
	cp "$b/kernel/.config" "$out/config-up"
	cp "$b/kernel-smp/.config" "$out/config-smp"
	[ -f "$work/smoke.txt" ] && cp "$work/smoke.txt" "$out/smoke.txt"
	{
		echo "unkernel $UNKERNEL_COMMIT"
		echo "podos patches:"
		(cd "$here" && sha256sum patches/unkernel/*.patch patches/linux/*.patch fragments/*.config)
		clang --version | sed -n 1p
		zig version
		node --version
	} >"$out/BUILDINFO.txt" 2>/dev/null
	python3 -I "$here/artifact.py" "$out"
	(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
	log "artifacts in $out"
	cat "$out/SHA256SUMS"
}

case "${1:-all}" in
all) step_source; step_fetch; step_toolchain; step_kernel; step_smoke; step_dist ;;
fetch) step_source; step_fetch ;;
listed) step_listed ;;
toolchain) step_toolchain ;;
source) step_source ;;
kernel) step_kernel ;;
bundle) step_bundle ;;
smoke) step_smoke ;;
forms) step_forms ;;
sdk) step_sdk ;;
dist) use_toolchain; step_dist ;;
*) echo "usage: $0 [all|source|fetch|toolchain|kernel|bundle|smoke|forms|sdk|dist|listed]" >&2; exit 64 ;;
esac
