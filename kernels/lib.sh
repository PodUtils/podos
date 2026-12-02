# SPDX-License-Identifier: 0BSD
# Shared helpers of the podos kernel builds, sourced (bash). The caller
# sets $work (work directory) and may set PODOS_DL (download cache).
# shellcheck shell=bash

kernels_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$kernels_dir/toolchain.env"

log() { printf '=== [%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die() { echo "${0##*/}: $*" >&2; exit "${2:-1}"; }

# fetch URL SHA256: download into the cache once, check the sum each time,
# and print the path. Exit 2 on a wrong sum.
fetch() {
	local url="$1" sum="$2" dl="${PODOS_DL:-$work/dl}" f
	f="$dl/${url##*/}"
	mkdir -p "$dl"
	if [ ! -f "$f" ]; then
		curl -qfsSL --retry 4 --retry-delay 5 -o "$f.part" "$url" || die "download failed: $url"
		mv "$f.part" "$f"
	fi
	echo "$sum  $f" | sha256sum -c --quiet - >/dev/null 2>&1 ||
		die "sha256 of $f is not $sum" 2
	printf '%s\n' "$f"
}

# ensure_tools DIR: clang (LLVM), Zig and Node from the pins, in DIR.
ensure_tools() {
	local t="$1" f
	if [ ! -x "$t/llvm/bin/clang" ]; then
		log "LLVM $LLVM_VERSION"
		f="$(fetch "$LLVM_URL" "$LLVM_SHA256")"
		rm -rf "$t/llvm" && mkdir -p "$t/llvm"
		# Only the tools and clang's resource directory: the full tree is
		# about 9 GB, and no build here needs its libraries or headers.
		tar -xJf "$f" -C "$t/llvm" --strip-components=1 --wildcards '*/bin/*' '*/lib/clang/*'
	fi
	if [ ! -x "$t/zig/zig" ]; then
		log "Zig $ZIG_VERSION"
		f="$(fetch "$ZIG_URL" "$ZIG_SHA256")"
		rm -rf "$t/zig" && mkdir -p "$t/zig"
		tar -xJf "$f" -C "$t/zig" --strip-components=1
	fi
	if [ ! -x "$t/node/bin/node" ]; then
		log "Node $NODE_VERSION"
		f="$(fetch "$NODE_URL" "$NODE_SHA256")"
		rm -rf "$t/node" && mkdir -p "$t/node"
		tar -xJf "$f" -C "$t/node" --strip-components=1
	fi
}
