# SPDX-License-Identifier: 0BSD
# The tools of the golden snapshot and of the system checks, sourced (bash or
# sh with bash as the shell of the caller):
#
#   . images/web/system/env.sh; web_env DIR
#
# It fetches the pinned node of kernels/toolchain.env, and upstream at the pin
# of kernels/unkernel (its js/ is the SDK), both into DIR, puts node on PATH
# and sets SRC to the checkout.
# shellcheck shell=bash

web_env() {
	local repo
	repo="$(git rev-parse --show-toplevel)"
	mkdir -p "$1"
	bash -c '. "$1/kernels/lib.sh"; ensure_node "$2"' - "$repo" "$1/tools" >&2 || return 1
	PODOS_WORK="$1/unkernel" "$repo/kernels/unkernel/build.sh" source >&2 || return 1
	export PATH="$1/tools/node/bin:$PATH" SRC="$1/unkernel/src"
}
