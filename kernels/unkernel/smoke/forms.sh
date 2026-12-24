#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Boot each form of the kernel to the base shell under Node: with a 32-bit
# memory (unkernel.wasm) and with a 64-bit memory (unkernel64.wasm), with one
# CPU and with two.
#
#   kernels/unkernel/smoke/forms.sh SRC DIR
#
# SRC is the upstream checkout, DIR holds the two bundles; node must be on
# PATH. Exit codes: 0 pass, 1 a form does not boot, 64 usage.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 SRC DIR" >&2; exit 64; }
here="$(cd "$(dirname "$0")" && pwd)"
src="$1" dir="$2" bad=0
form() { # form BUNDLE CPUS WIDE
	local line
	if line="$(timeout 300 node "$here/boot.mjs" "$src" "$dir/$1" --cpus "$2" 2>&1)" && grep -q '"release":"[^"]*-podos' <<<"$line" &&
		grep -q "\"cpus\":$2,\"wide\":$3," <<<"$line"; then
		echo "forms: $1, $2 CPUs: pass: $line"
	else
		echo "forms: $1, $2 CPUs: fail: $line" >&2
		bad=1
	fi
}
form unkernel.wasm 1 false
form unkernel.wasm 2 false
form unkernel64.wasm 1 true
form unkernel64.wasm 2 true
exit "$bad"
