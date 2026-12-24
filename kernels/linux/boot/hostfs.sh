#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The hostfs check of the UML targets (GitHub #77). A guest with hostfs=DIR
# works on files in DIR, sets attributes, and tries each way out of DIR: a
# mount of a link or of "..", and a directory or a file that a second mount
# replaces by a link (hostfs-init.c). Then this script looks at the files
# beside DIR. Three boots: a host with openat2(), a host without it (a seccomp
# filter), and hostfs=DIR,links with hostfs_owner=.
#
#   kernels/linux/boot/hostfs.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel.
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/hostfs"
d="$(realpath "$3/hostfs")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)"
fail() { echo "boot check $name: fail: hostfs: $*" >&2; exit 1; }
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/root/init" "$here/hostfs-init.c"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/no-openat2" "$here/no-openat2.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"

# outside: what a guest must not see or change. Its state in one text.
outside() { (cd "$d/w/outside" && find . -printf '%p %y %m %s %n %l\n' | LC_ALL=C sort && cat secret secret2 victim); }

boot() { # boot LABEL HOSTFS WORDS...: a new share, then one guest
	local label="$1" hostfs="$2" log="$d/$1.log" rc=0 before x=1
	shift 2
	rm -rf "$d/w" && mkdir -p "$d/w/share" "$d/w/outside/dir"
	printf secret >"$d/w/outside/secret" && printf secret2 >"$d/w/outside/secret2" && printf victim >"$d/w/outside/victim"
	ln -s share "$d/w/share-link"
	printf host >"$d/w/share/host-file" && ln -s ../outside "$d/w/share/up.host"
	python3 -I -c 'import os, sys; os.setxattr(sys.argv[1], "user.host", b"host")' "$d/w/share/host-file" 2>/dev/null || x=0
	[ "$label" != links ] || mv "$d/w/share/up.host" "$d/w/share/up"
	before="$(outside)"
	env TMPDIR="$d/tmp" timeout -k 10 180 "${run[@]}" "$image" mem=256M "hostfs=$hostfs" "out=$d/w/outside" "xattr=$x" "$@" \
		initrd="$d/init.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid="hostfs-$label" panic=-1 </dev/null >"$log" 2>&1 || rc=$?
	grep -a '^hostfs: ' "$log" | tr -d '\r' | sed "s/^hostfs: /boot check $name: hostfs ($label): /" || true
	[ "$(outside)" = "$before" ] || { diff <(echo "$before") <(outside) >&2 || true; fail "$label: the guest changed files outside of its directory"; }
	if ! grep -aq 'PODOS-BOOT-OK' "$log" || [ "$rc" != 0 ]; then
		grep -a '^hostfs: ' "$log" >/dev/null || tail -n 12 "$log" | cut -c1-200 >&2
		fail "$label: exit $rc"
	fi
	[ "$label" != links ] || grep -aq 'hostfs: hostfs=DIR,links, and the user of this kernel can write to DIR' "$log" ||
		fail "links: no warning in the kernel log that the guest can write to DIR"
	[ "$x" = 1 ] || echo "boot check $name: hostfs ($label): attributes: skipped: the file system of $d has no user.*"
	[ "$x" = 0 ] || [ "$label" = links ] || [ "$(python3 -I -c 'import os, sys; print(os.getxattr(sys.argv[1], "user.one").decode())' "$d/w/share/sub/x")" = 1st ] ||
		fail "$label: the host does not have the attribute that the guest set"
}

t0=$SECONDS
run=()
walk=0; ! "$d/no-openat2" -test || walk=1
boot plain "$d/w/share-link" "walk=$walk" "$@"	# DIR itself may be a link
run=("$d/no-openat2")
boot walk "$d/w/share-link" walk=1 "$@"
run=()
boot links "$d/w/share,links" mode=links hostfs_owner=1000 "$@"
echo "boot check $name: hostfs: no way out of the directory of hostfs= (with openat2(): $([ "$walk" = 0 ] && echo yes || echo "the host has none"), without it, with links) ($((SECONDS - t0)) s)${*:+: $*}"
rm -rf "${d:?}"
