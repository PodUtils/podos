#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check the rules of kernels/linux/builtin.list: the options that a
# kernel target must have as written (built-in guest drivers, VPS boot
# drivers, /proc/config.gz, the default tuning).
#
#   kernels/linux/check-builtin.sh config TARGET CONFIG
#       each rule of TARGET against a .config (the config step of build.sh)
#   kernels/linux/check-builtin.sh fragments [TARGET...]
#       each NAME=y rule against the podos fragments of the target, the
#       last fragment wins (scripts/check.sh; default: every target)
#
# It prints one line per fault. Exit codes: 0 every rule holds, 1 an
# input is missing, 3 a rule does not hold, 64 usage.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
list="${BUILTIN_LIST:-$here/builtin.list}"
usage() { echo "usage: $0 config TARGET CONFIG | fragments [TARGET...]" >&2; exit 64; }
[ -f "$list" ] || { echo "check-builtin: no rule table $list" >&2; exit 1; }

# rules TARGET: the options of each rule whose globs match TARGET, one per
# line, as .config writes them (CONFIG_NAME=VALUE).
rules() (
	# No path expansion: a glob of the table names targets, not files.
	set -f
	grep -v -E '^[[:space:]]*(#|$)' "$list" | while read -r globs opts; do
		hit=""
		for g in $(echo "$globs" | tr ',' ' '); do
			# shellcheck disable=SC2254
			case "$1" in $g) hit=1 ;; esac
		done
		[ -n "$hit" ] || continue
		for o in $opts; do
			case "$o" in
			*=*) echo "CONFIG_$o" ;;
			*) echo "CONFIG_$o=y" ;;
			esac
		done
	done
)

# missing WANT HAVE: the lines of WANT that HAVE does not hold, as
# "  CONFIG_X=V (HAVE: what it has)". HAVE holds CONFIG_ lines; the last
# line of a name wins; "# CONFIG_X is not set" and CONFIG_X=n are unset.
missing() {
	awk -v src="$3" '
		function key(l) {
			if (l ~ /^CONFIG_[A-Za-z0-9_]+=/) { sub(/=.*/, "", l); return l }
			if (l ~ /^# CONFIG_[A-Za-z0-9_]+ is not set$/) { l = substr(l, 3); sub(/ is not set$/, "", l); return l }
			return ""
		}
		FILENAME == ARGV[1] { want[NR] = $0; n = NR; next }
		{ k = key($0); if (k != "") have[k] = ($0 ~ /^#/ || $0 ~ /=n$/) ? "not set" : $0 }
		END {
			for (i = 1; i <= n; i++) {
				w = want[i]; k = key(w)
				h = (k in have) ? have[k] : "not set"
				if (h != w) print "  " w " (" src ": " h ")"
			}
		}' "$1" "$2"
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mode="${1:-}"
[ "$#" -gt 0 ] && shift
case "$mode" in
config)
	[ "$#" -eq 2 ] || usage
	[ -f "$here/targets/$1.env" ] || { echo "check-builtin: no target $1" >&2; exit 1; }
	[ -f "$2" ] || { echo "check-builtin: no config $2" >&2; exit 1; }
	rules "$1" >"$tmp/want"
	bad=$(missing "$tmp/want" "$2" .config)
	if [ -n "$bad" ]; then
		echo "check-builtin: $1: $2 lacks a rule of builtin.list:" >&2
		echo "$bad" >&2
		exit 3
	fi
	echo "check-builtin: $1: $(wc -l <"$tmp/want") rules of builtin.list hold"
	;;
fragments)
	if [ "$#" -eq 0 ]; then
		# The target names have no space (targets/NAME.env).
		# shellcheck disable=SC2046
		set -- $(cd "$here/targets" && ls -- *.env | sed 's/\.env$//')
	fi
	fail=0
	for t in "$@"; do
		[ -f "$here/targets/$t.env" ] || { echo "check-builtin: no target $t" >&2; exit 1; }
		frags=$(sed -n 's/^FRAGMENTS="\(.*\)"$/\1/p' "$here/targets/$t.env")
		[ -n "$frags" ] || { echo "check-builtin: $t: no FRAGMENTS line" >&2; exit 1; }
		# A valued rule (a string Kconfig derives) is for the config step only.
		rules "$t" | grep -E '=y$' >"$tmp/want" || true
		: >"$tmp/frags"
		for f in $frags; do cat "$here/fragments/$f" >>"$tmp/frags"; done
		bad=$(missing "$tmp/want" "$tmp/frags" fragments)
		if [ -n "$bad" ]; then
			echo "check-builtin: $t: the fragments ($frags) do not set a rule of builtin.list:" >&2
			echo "$bad" >&2
			fail=1
		fi
	done
	[ "$fail" = 0 ] || exit 3
	;;
*) usage ;;
esac
