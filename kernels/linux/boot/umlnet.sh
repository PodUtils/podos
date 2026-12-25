#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Two UML guests with the same src= of the bess transport, for check.sh
# (sourced; it sets target, dir, image and here).
# shellcheck shell=bash disable=SC2154

# same_src_boots WORD...: guest one has the socket and goes on with its
# network. Guest two gets the same src=: its vec0 must not come up, one line
# of its kernel log must say why, and it must not take the socket away (patch
# 0011). WORD: more words of the command line.
same_src_boots() {
	local d="$dir/samesrc" l="boot check $target: one src= for two guests" p g peer one=0
	rm -rf "$d" && mkdir -p "$d/root" "$d/one" "$d/two" "$d/tmp"
	cp "$dir/root/init" "$d/root/init"
	for g in one two; do
		if [ $g = one ]; then printf '%s\n' "net vec0 10.53.0.2/24 10.53.0.1" "idle 6000" "vecnet vec0 10.53.0.1"
		else echo "net vec0 10.53.0.3/24 10.53.0.1"; fi >"$d/root/checks"
		(cd "$d/root" && printf 'checks\ninit\n' | cpio -o -H newc --quiet) >"$d/$g.cpio"
	done
	python3 -I "$here/uml-net.py" bess "$d/peer" 10.53.0.1 170 2>/dev/null &
	peer=$!
	for _ in $(seq 50); do [ -S "$d/peer" ] && break; sleep 0.1; done
	run_guest() {
		env TMPDIR="$d/tmp" timeout -k 5 160 "$image" mem=256M "${@:2}" initrd="$d/$1.cpio" con0=fd:0,fd:1 con=null \
			uml_dir="$d/$1" umid="$1" panic=-1 "vec0:transport=bess,dst=$d/peer,src=$d/src" </dev/null >"$d/$1.log" 2>&1
	}
	run_guest one "$@" &
	p=$!
	for _ in $(seq 300); do grep -aq 'podos-boot: idle' "$d/one.log" && break; sleep 0.1; done
	run_guest two "$@" || true
	wait "$p" || one=1
	kill "$peer" 2>/dev/null || true
	wait "$peer" 2>/dev/null || true
	if [ "$one" != 0 ] || ! grep -aq 'PODOS-BOOT-OK' "$d/one.log"; then
		grep -a 'podos-boot\|open:\|panic' "$d/one.log" >&2
		echo "$l: fail: guest one lost its network" >&2; exit 1
	fi
	if grep -aq 'PODOS-BOOT-OK' "$d/two.log" || [ "$(grep -ac 'bess open: src=.* is in use by another process' "$d/two.log")" != 1 ]; then
		grep -a 'podos-boot\|open\|panic' "$d/two.log" >&2
		echo "$l: fail: guest two took the socket, or its kernel log does not say one time that src= is in use" >&2; exit 1
	fi
	echo "$l: the second one says that it is in use, the first one keeps its network"
}
