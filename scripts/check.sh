#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The gate of podos: the checks that CI runs on each push (ci.yml), and that
# a session runs before a push. Each check prints one line per fault.
#
#   scripts/check.sh [all|lines|shell|actions|pins|kernel|manifests|seed|systems|dropin|boot|commits|record] [REV...]
#
#   lines    a source file has at most 500 lines (AGENTS.md, section 1), and
#            no tracked file has a conflict marker of git
#   shell    shellcheck (warning level) on each shell script, and no pipe into
#            a reader that stops early (head, grep -q, grep -m) in a script
#            with pipefail: the writer can get SIGPIPE, so the exit code of
#            the pipe is a race
#   actions  each `uses:` of a workflow names a full commit SHA, and a workflow
#            that calls another one grants what its jobs ask for
#            (workflow-permissions.py)
#   pins     each URL of a kernel pin has a SHA-256 or a commit
#            (scripts/check-pins.sh also fetches them)
#   kernel   the podos fragments of each kernel target set each NAME=y
#            rule of kernels/linux/builtin.list, and no file but Markdown
#            sets zswap.zpool or ipv6.disable on a command line; each
#            patch file is in the list of a target, and the other way
#            (kernels/linux/check-patches.sh)
#   manifests  the table tests: the release manifests, the UML trust
#            note, the UML base and checkpoint tools, the parsers of the
#            pin-spread and getcpu measurements, the storage tools of QEMU,
#            the vDSO clock fixture
#   systems  the layers and the kept package files of images/systems
#            (layers_test.py, kept-test.sh), and of the copies of kernels/kept.sh
#   seed     the table tests of the machine seed and the data disk key
#            (images/boot/seed-test.sh, data-disk-test.sh)
#   dropin   the Docker drop-in of agent-box (images/boot/dropin-test.sh)
#   boot     /init of the boot check (kernels/linux/boot/check.sh) builds with
#            the pinned zig, -static -Os -Werror, for each of six triples;
#            skips when the zig is absent (PODOS_WORK, kernels/linux/build.sh)
#   commits  .githooks/commit-msg --self-test, and --range REV... when REV
#            is given (CI gives the pushed range)
#   record   cargo todo check (TODO/RULES.md)
#
# all runs the parts side by side and prints their lines in the order above.
# Exit codes: 0 every check passed, 1 a check failed, 64 usage.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
fail=0
bad() { echo "check: $*" >&2; fail=1; }

# The source files: what git tracks, without patches, kernel configs and
# Markdown (the line cap is for code).
sources() {
	git ls-files | grep -E '\.(sh|c|h|rs|py|mjs|ts|yml|yaml|toml)$|^\.githooks/|^scripts/' |
		grep -v -E '^kernels/.*/patches/'
}

check_lines() {
	for f in $(sources); do
		n=$(wc -l <"$f")
		[ "$n" -le 500 ] || bad "$f: $n lines (at most 500)"
	done
	for f in $(git grep -lIE '^(<<<<<<<|>>>>>>>)( |$)' || true); do
		bad "$f: a conflict marker of git"
	done
}

check_shell() {
	command -v shellcheck >/dev/null || { bad "shellcheck is not installed"; return; }
	files=$(git ls-files | while read -r f; do
		case "$f" in
		*.sh | .githooks/*) echo "$f" ;;
		*) head -n 1 "$f" 2>/dev/null | grep -q '^#!.*sh$' && echo "$f" ;;
		esac
	done | grep -v -E '^kernels/.*/patches/')
	# SC1090/SC1091: the sourced files are found at run time. One process for
	# each file, as many as there are CPUs: one process for all takes minutes.
	echo "$files" | xargs -P "$(nproc)" -n 1 shellcheck -S warning -e SC1090,SC1091 || bad "shellcheck found faults"
	want=$(sed -n 's/^SHELLCHECK_VERSION=//p' images/pin.env)
	have=$(shellcheck --version | sed -n 's/^version: //p')
	[ "$(printf '%s\n' "$want" "$have" | sort -V | sed -n 1p)" = "$want" ] ||
		echo "check: shell: shellcheck $have is older than $want (images/pin.env): it finds less"
	check_pipes "$files"
}

# SC2337 of shellcheck sees grep only, and only where the same file sets
# pipefail. This looks at each bash file with pipefail, and at each part that
# such a file sources (its first lines name the shell for shellcheck). Write
# "| sed -n 1p" for "| head -n 1", and "grep -q X < <(CMD)" for "CMD | grep -q X".
early="(^|[^|])[|][[:space:]]*(head([[:space:]]|\$)|[ef]?grep[[:space:]]([^|&;)]*[[:space:]])?(-[a-zA-Z]*[qm]|--quiet|--max-count)|sed[[:space:]][^|]*[0-9\$/;{ ]q([;} '\"]|\$)|awk[[:space:]][^|]*[{; ]exit)"
check_pipes() {
	# shellcheck disable=SC2086
	out=$(grep -lE '^[[:space:]]*set -[a-z]+ pipefail|^# shellcheck shell=bash' $1 | while read -r f; do
		grep -nE "$early" "$f" | grep -vE '^[0-9]+:[[:space:]]*#' | sed "s|^|$f:|"
	done)
	[ -z "$out" ] || { echo "$out" | sed 's/^/check: a reader that stops early, with pipefail: /' >&2; fail=1; }
}

# The parts of all at the same time; each has its log, printed in this order.
check_all() {
	logs=$(mktemp -d) || { bad "no temporary directory"; return; }
	parts="lines shell actions pins kernel manifests seed systems dropin boot commits record"
	for p in $parts; do
		(
			if [ "$p" = commits ]; then sh "$root/scripts/check.sh" "$p" "$@"; else sh "$root/scripts/check.sh" "$p"; fi >"$logs/$p" 2>&1
			echo "$?" >"$logs/$p.rc"
		) &
	done
	wait
	for p in $parts; do
		cat "$logs/$p"
		[ "$(cat "$logs/$p.rc" 2>/dev/null)" = 0 ] || bad "$p failed"
	done
	rm -rf "$logs"
}

check_actions() {
	out=$(for f in .github/workflows/*.yml; do
		grep -n -E '^\s*-?\s*uses:' "$f" | while IFS= read -r l; do
			ref=$(echo "$l" | sed -E 's/.*uses:\s*//; s/\s+#.*//')
			case "$ref" in
			./*) ;; # a local workflow or action
			PodUtils/podcrates/*@v[0-9]*) ;; # the pinned tag of podcrates (AGENTS.md, section 9)
			*@*) echo "$ref" | grep -q -E '@[0-9a-f]{40}$' ||
				echo "$f:${l%%:*}: $ref is not pinned by a full commit SHA" ;;
			*) echo "$f:${l%%:*}: $ref names no version" ;;
			esac
		done
	done)
	[ -z "$out" ] || { echo "$out" | sed 's/^/check: /' >&2; fail=1; }
	python3 -I scripts/workflow-permissions.py || bad "a call of a workflow grants too little (scripts/workflow-permissions.py)"
}

# Each *_URL of a pin file has a *_SHA256 of 64 hex digits, and each
# *_COMMIT (or SRC_COMMIT) has 40 hex digits.
check_pins() {
	out=$(for f in kernels/toolchain.env kernels/unkernel/pin.env kernels/linux/boot/qemu.env kernels/linux/targets/*.env; do
		awk -v f="$f" '
			/^[A-Z0-9_]+_URL=/ { split($0, a, "="); url[a[1]] = NR }
			/^[A-Z0-9_]+_SHA256=/ { split($0, a, "="); sha[a[1]] = a[2] }
			/^[A-Z0-9_]+_COMMIT=/ { split($0, a, "="); if (a[2] !~ /^[0-9a-f]{40}$/) print f ":" NR ": " a[1] " is not a commit of 40 hex digits" }
			/^SRC_KIND=/ { split($0, a, "="); kind = a[2] }
			END {
				for (u in url) {
					p = u; sub(/_URL$/, "", p)
					if (p == "SRC" && kind == "git") continue
					if (!((p "_SHA256") in sha)) { print f ":" url[u] ": " u " has no " p "_SHA256"; continue }
					if (sha[p "_SHA256"] !~ /^[0-9a-f]{64}$/) print f ": " p "_SHA256 is not 64 hex digits"
				}
			}' "$f"
	done)
	[ -z "$out" ] || { echo "$out" | sed 's/^/check: /' >&2; fail=1; }
}

# The zswap.zpool option is gone from Linux 6.18 and later, and podos
# keeps IPv6 on (GitHub #22). The record (Markdown) may name them.
check_kernel() {
	sh kernels/linux/check-builtin.sh fragments >/dev/null || bad "a kernel target breaks a rule of builtin.list"
	sh kernels/linux/check-kfunc-btf.sh --self-test || bad "the self-test of kernels/linux/check-kfunc-btf.sh failed"
	sh kernels/linux/check-patches-test.sh || bad "the table test of kernels/linux/check-patches.sh failed"
	sh kernels/linux/check-patches.sh || bad "the patch files and the lists of the targets disagree"
	out=$(git grep -n -E 'zswap[.]zpool=|ipv6[.]disable=' -- ':!*.md' || true)
	[ -z "$out" ] || { echo "$out" | sed 's/^/check: a command line option that podos does not use: /' >&2; fail=1; }
}

# The table tests in Python: each uses only files that it makes. The
# fixture of vdso-elapsed.h (the clock check of bench.c) needs a host cc.
check_manifests() {
	for t in scripts/manifests-test.py kernels/linux/tests/bootreq-test.py scripts/uml-trust-test.py images/boot/uml-base-test.py \
		kernels/checkpoint/test.py kernels/linux/boot/pin-spread-test.py \
		kernels/tests/getcpu/report_test.py hypervisors/qemu/storage-manifest-test.py; do
		out=$(python3 -I "$t" 2>&1) || { echo "$out" | tail -n 20 >&2; bad "the table tests of $t failed"; }
	done
	command -v cc >/dev/null || { echo "check: manifests: skip: no cc for the vDSO clock fixture"; return; }
	tmp=$(mktemp -d) || { bad "manifests: no temporary directory"; return; }
	{ cc -std=c11 -Wall -Wextra -Werror kernels/linux/boot/tests/vdso-elapsed.c -o "$tmp/t" && "$tmp/t"; } >"$tmp/log" 2>&1 ||
		{ cat "$tmp/log" >&2; bad "the vDSO clock fixture failed (kernels/linux/boot/tests/vdso-elapsed.c)"; }
	rm -rf "$tmp"
}

check_seed() {
	sh images/boot/seed-test.sh >/dev/null || bad "the seed tests failed (images/boot/seed-test.sh)"
	sh images/boot/data-disk-test.sh || bad "the data disk seed tests failed"
}

check_systems() {
	out=$(bash kernels/kept-test.sh 2>&1) || { echo "$out" | grep -v ': pass$' >&2; bad "kernels/kept-test.sh failed"; }
	bash kernels/kept.sh check kernels/unkernel/sources.list || bad "a file of the unkernel build has one source only (locks.yml, the system unkernel, keeps a copy)"
	out=$(python3 -I images/systems/layers_test.py 2>&1) || { echo "$out" | tail -n 20 >&2; bad "images/systems/layers_test.py failed"; }
	out=$(bash images/systems/kept-test.sh 2>&1) || { echo "$out" | grep -v ': pass$' >&2; bad "images/systems/kept-test.sh failed"; }
	# A lock with no release that keeps its files is a pin that goes away.
	for s in arch alpine; do bash images/systems/kept.sh check "$s" || bad "the package files of $s are not kept"; done
}

check_dropin() {
	sh images/boot/dropin-test.sh >/dev/null || bad "the drop-in test failed (images/boot/dropin-test.sh)"
}

# The file list is that of the "$zig" cc line of check.sh, so that the two
# never drift. A source that holds code of one architecture without an
# #if fails here, for the triple named.
check_boot() {
	zig="${PODOS_WORK:-$root/.work/linux}/tools/zig/zig"
	[ -x "$zig" ] || { echo "check: boot: skip: no pinned zig at $zig (kernels/linux/build.sh TARGET source installs it)"; return; }
	b=kernels/linux/boot
	# shellcheck disable=SC2016 # words of the inner shell
	files=$(bash -c 'here=$1; . "$1/initsrc.sh" && echo "${init_src[@]}"' _ "$b")
	[ -n "$files" ] || { bad "boot: no source file in $b/initsrc.sh"; return; }
	tmp=$(mktemp -d) || { bad "boot: no temporary directory"; return; }
	# Run the native child controls before cross-compiling the guest init.
	"$zig" cc -target native-linux-musl -static -Os -Werror -o "$tmp/bench-child-test" "$b/bench-child-test.c" &&
		"$tmp/bench-child-test" >"$tmp/child.log" 2>&1 ||
		{ cat "$tmp/child.log" 2>/dev/null >&2; bad "boot: fork/exec benchmark controls"; }
	for t in x86_64 aarch64 riscv64 powerpc64le s390x loongarch64; do
		# shellcheck disable=SC2086
		"$zig" cc -target "$t-linux-musl" -static -Os -Werror -o "$tmp/init" $files >"$tmp/log" 2>&1 ||
			{ head -n 5 "$tmp/log" >&2; bad "boot: $t-linux-musl: /init does not build"; }
	done
	rm -rf "$tmp"
}

check_commits() {
	sh .githooks/commit-msg --self-test >/dev/null || bad "the self-test of .githooks/commit-msg failed"
	if [ "$#" -gt 0 ]; then
		sh .githooks/commit-msg --range "$@" || bad "a commit of $* has an agent attribution line"
	fi
}

check_record() {
	command -v cargo >/dev/null || { bad "cargo is not installed"; return; }
	cargo todo check || bad "the record disagrees (cargo todo check)"
}

what="${1:-all}"
[ "$#" -gt 0 ] && shift
case "$what" in
all) check_all "$@" ;;
lines) check_lines ;;
shell) check_shell ;;
actions) check_actions ;;
pins) check_pins ;;
kernel) check_kernel ;;
manifests) check_manifests ;;
seed) check_seed ;;
systems) check_systems ;;
dropin) check_dropin ;;
boot) check_boot ;;
commits) check_commits "$@" ;;
record) check_record ;;
*) echo "usage: $0 [all|lines|shell|actions|pins|kernel|manifests|seed|systems|dropin|boot|commits|record] [REV...]" >&2; exit 64 ;;
esac
[ "$fail" = 0 ] && echo "check: $what: pass"
exit "$fail"
