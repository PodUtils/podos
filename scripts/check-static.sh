#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check that each named ELF file is statically linked: no PT_INTERP program
# header and no DT_NEEDED entry (AGENTS.md, section 2). Every helper binary
# that podos ships or runs in a guest passes this check.
#
#   scripts/check-static.sh FILE...
#
# READELF names the readelf to use (default: llvm-readelf, then readelf).
# Exit codes: 0 every file is static, 1 a file is not (or is not ELF),
# 64 usage.
set -u

[ "$#" -ge 1 ] || { echo "usage: $0 FILE..." >&2; exit 64; }
re="${READELF:-}"
if [ -z "$re" ]; then
	if command -v llvm-readelf >/dev/null; then re=llvm-readelf; else re=readelf; fi
fi
command -v "$re" >/dev/null || { echo "check-static: no $re" >&2; exit 1; }
fail=0
for f in "$@"; do
	if ! head -c 4 "$f" 2>/dev/null | grep -q 'ELF'; then
		echo "check-static: $f: not an ELF file" >&2
		fail=1
		continue
	fi
	if "$re" -l -W "$f" 2>/dev/null | grep -q 'INTERP'; then
		echo "check-static: $f: has PT_INTERP (dynamically linked)" >&2
		fail=1
	elif "$re" -d -W "$f" 2>/dev/null | grep -q 'NEEDED'; then
		echo "check-static: $f: has DT_NEEDED" >&2
		fail=1
	else
		echo "static: $f"
	fi
done
exit "$fail"
