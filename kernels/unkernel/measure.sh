#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Measure each option group of fragments/podos.config: the size that it adds
# to the one-CPU kernel (32-bit memory), the boot time and the memory
# (OPTIONS.md).
#
#   kernels/unkernel/measure.sh build [GROUP...]  build the base and each group
#   kernels/unkernel/measure.sh boot [RUNS [GROUP...]]  boot them in turns
#                                                 (default 11 times, all)
#   kernels/unkernel/measure.sh table             print the table (Markdown)
#
# A group is a "#@ NAME" part of fragments/podos.config, or a file
# options/NAME.config (options that the bundle leaves out). `base` has no
# group; `all` has each group of the fragment. A+B builds two groups together
# (all+iouring). Needs a finished kernels/unkernel/build.sh kernel (or bundle) in
# PODOS_WORK.
# `boot` takes the lock file BENCH_LOCK, when it is set, for the timed runs.
# Exit codes: 0 done, 1 a build or a boot failed, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
work="${PODOS_WORK:-$repo/.work/unkernel}"
src="$work/src"
m="$work/measure"
fragment="$here/fragments/podos.config"
. "$repo/kernels/lib.sh"
export PATH="$work/tools/llvm/bin:$work/tools/zig:$work/tools/node/bin:$PATH" ZIG="$work/tools/zig/zig"

group_names() { sed -n 's/^#@ //p' "$fragment" | grep -vx base; }
group() { awk -v g="$1" '/^#@ / { on = $2 == g } on' "$fragment"; }
all_names() { echo base; group_names; (cd "$here/options" && ls *.config | sed 's/\.config$//'); echo all; }

build_one() {
	local p x g="$1" d="$m/$1" frag="$m/frag/measure.config"
	mkdir -p "$d" "$m/frag"
	{
		group base
		for p in ${g//+/ }; do
			case "$p" in
			base) ;;
			all) for x in $(group_names); do group "$x"; done ;;
			*) if [ -f "$here/options/$p.config" ]; then cat "$here/options/$p.config"; else group "$p"; fi ;;
			esac
		done
	} >"$frag"
	grep -q '^CONFIG_\|^# CONFIG_' "$frag" || die "no group $g" 64
	# The result of the same options stays; changed options are a new build.
	if [ -f "$d/size" ] && cmp -s "$frag" "$d/fragment"; then return 0; fi
	rm -f "$d/size" "$d/boot.jsonl"
	cp "$frag" "$d/fragment"
	# Start from the objects of the base build.
	[ -d "$d/kernel" ] || { mkdir -p "$d/kernel"; [ ! -d "$m/base/kernel/arch" ] || cp -a "$m/base/kernel/." "$d/kernel/"; }
	rm -f "$d/kernel/.config"
	log "measure: build $g"
	(cd "$src" && KW_BUILD="$d" KW_EXTRA_FRAGS="$frag" kernel/build.sh kernel) >"$d/build.log" 2>&1 ||
		{ tail -n 20 "$d/build.log" >&2; die "the build of $g failed"; }
	cp "$d/kernel/vmlinux32.wasm" "$d/vmlinux32.wasm"
	cp "$d/kernel/.config" "$d/config"
	printf '%s %s\n' "$(stat -c %s "$d/vmlinux32.wasm")" "$(gzip -9n <"$d/vmlinux32.wasm" | wc -c)" >"$d/size"
	# Only the base keeps its objects.
	[ "$g" = base ] || rm -r "${d:?}/kernel"
}

step_boot() {
	local runs="$1" g
	shift
	local names="${*:-$(all_names)}"
	for g in $names; do [ ! -d "$m/$g" ] || : >"$m/$g/boot.jsonl"; done
	for _ in $(seq "$runs"); do
		for g in $names; do
			[ -f "$m/$g/vmlinux32.wasm" ] || continue
			node "$here/smoke/boot.mjs" "$src" "$m/$g/vmlinux32.wasm" --initrd "$src/vendor/build/initramfs/base.cpio" --mem 512 >>"$m/$g/boot.jsonl"
		done
	done
}

step_table() {
	# shellcheck disable=SC2046
	python3 -I - "$m" $(all_names) <<'PY'
import json, os, statistics as st, sys
m, names = sys.argv[1], sys.argv[2:]
def load(g):
    size = [int(x) for x in open(f"{m}/{g}/size").read().split()]
    p = f"{m}/{g}/boot.jsonl"
    rows = [json.loads(l) for l in open(p)] if os.path.exists(p) else []
    med = lambda k: st.median(r[k] for r in rows) if rows else 0
    return size, med("ms"), med("init_ms"), med("avail"), len(rows)
b = load("base")
print("| Group | raw bytes | gzip -9 | kernel to /init, ms | boot to a command, ms | MemAvailable, KiB |")
print("| --- | ---: | ---: | ---: | ---: | ---: |")
print(f"| base | {b[0][0]} | {b[0][1]} | {b[2]:.0f} | {b[1]:.0f} | {b[3]:.0f} |")
for g in names[1:]:
    if not os.path.exists(f"{m}/{g}/size"):
        continue
    r = load(g)
    print(f"| {g} | {r[0][0]-b[0][0]:+d} | {r[0][1]-b[0][1]:+d} | {r[2]-b[2]:+.0f} | {r[1]-b[1]:+.0f} | {r[3]-b[3]:+.0f} |")
print(f"\nMedians of {b[4]} boots in turns, one CPU, 512 MiB.")
PY
}

case "${1:-}" in
build)
	shift
	build_one base
	# shellcheck disable=SC2046
	[ $# -gt 0 ] || set -- $(all_names)
	for g in "$@"; do build_one "$g"; done
	;;
boot)
	if [ -n "${BENCH_LOCK:-}" ]; then exec 9>>"$BENCH_LOCK"; flock 9; fi
	shift
	[ $# -gt 0 ] || set -- 11
	step_boot "$@"
	;;
table) step_table ;;
*) echo "usage: $0 build [GROUP...]|boot [RUNS [GROUP...]]|table" >&2; exit 64 ;;
esac
