#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Exercise the toolchain entry point offline with cached fixture executables.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../toolchain.env"
export PODOS_WORK
PODOS_WORK=$(mktemp -d)
trap 'rm -rf "$PODOS_WORK"' EXIT
t=$PODOS_WORK/tools
mkdir -p "$t"/{llvm/bin,zig,node/bin} "$PODOS_WORK/bin"
export PATH="$PODOS_WORK/bin:$PATH"
stub() {
	printf '#!/bin/sh\necho "%s"\nexit %s\n' "$2" "${3:-0}" >"$1"
	chmod +x "$1"
}
stub "$PODOS_WORK/bin/curl" offline 1
clang=$t/llvm/bin/clang zig=$t/zig/zig node=$t/node/bin/node
check() { bash "$here/build.sh" toolchain; }
reject() {
	local rc=0
	check >"$PODOS_WORK/log" 2>&1 || rc=$?
	[[ $rc == "$1" ]]
	grep -Fq "$2" "$PODOS_WORK/log"
}
stub "$clang" "clang version $LLVM_VERSION (fixture)"
stub "$zig" "$ZIG_VERSION"
stub "$node" "v$NODE_VERSION"
check
stub "$clang" "clang version ${LLVM_VERSION}0"
reject 2 "expected clang"
stub "$clang" "clang version $LLVM_VERSION"
stub "$zig" "${ZIG_VERSION}0"
reject 2 "expected Zig"
stub "$zig" "$ZIG_VERSION"
stub "$node" "v$NODE_VERSION" 1
reject 2 "expected Node"
rm "$node"
reject 1 "download failed"
