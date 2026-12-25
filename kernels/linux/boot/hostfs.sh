#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The hostfs check of the UML targets (GitHub #77). A guest works on the files
# that the host shares, and tries each way to reach another one (hostfs-init.c
# has the attacks). Then this script looks at the files beside the shares.
#
#   kernels/linux/boot/hostfs.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel. The boots:
#   plain, walk   hostfs=DIR, on a host with openat2() and on one without it
#   wrong         shares with which the kernel must not start
#   shares        hostfs.NAME=, and mconsole
#   keep          what mconsole changed holds after a reboot of the guest
#   absent        a share whose directory comes later
#   append        hostfs=DIR,append
#   owner         uid 1000 works on a share with hostfs_owner=1000, and another
#                 user may not. The host moves a mounted directory out of DIR
#   super         device nodes and setuid files, also with a kernel that is root
#                 on the host (needs root or sudo)
#   closed, all   no hostfs= at all, and hostfs=/
#   root          DIR as the root file system, and the same with no hostfs=
# HOSTFS_ROOT=require makes a missing root a failure.
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
umask 022	# the rights of the shares are part of the check
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/hostfs"
d="$(realpath "$3/hostfs")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)"
kernel=""
fail() { [ -z "$kernel" ] || kill -KILL "$kernel" 2>/dev/null || true; echo "boot check $name: fail: hostfs: $*" >&2; exit 1; }
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/root/init" "$here/hostfs-init.c" "$here/hostfs-user.c"
"$zig" cc -target x86_64-linux-musl -static -Os -o "$d/no-openat2" "$here/no-openat2.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
w="$d/w" words=("$@")

# fresh: new directories. outside: what a guest must not see or change, as text.
fresh() {
	rm -rf "$w" && mkdir -p "$w/share" "$w/outside/dir" "$w/one/sub" "$w/two" "$w/late"
	printf secret >"$w/outside/secret" && printf secret2 >"$w/outside/secret2" && printf victim >"$w/outside/victim"
	printf host >"$w/share/host-file" && ln -s ../outside "$w/share/up.host" && ln -s outside "$w/planted"
	printf one >"$w/one/file" && printf two >"$w/two/file" && printf sub >"$w/one/sub/file" && printf late >"$w/late/file"
	x=1
	python3 -I -c 'import os, sys; os.setxattr(sys.argv[1], "user.host", b"host")' "$w/share/host-file" 2>/dev/null || x=0
}
outside() { (cd "$w/outside" && find . -printf '%p %y %m %s %n %l\n' | LC_ALL=C sort && cat secret secret2 victim) 2>&1; }

run=() uml="$d/uml"
start() { # start LABEL WORDS...: one guest, in the background
	log="$d/$1.log"
	env TMPDIR="$d/tmp" timeout -k 10 180 "${run[@]}" "$image" mem=256M "mode=$1" "out=$w/outside" "xattr=$x" "${@:2}" "${words[@]}" \
		con0=fd:0,fd:1 con=null ${uml:+"uml_dir=$uml"} umid=hostfs panic=-1 </dev/null >"$log" 2>&1 &
	kernel=$!
}
# refused TEXT WORDS...: the kernel does not start, and says why.
refused() {
	local rc=0 why="$1"
	start wrong "$initrd" "${@:2}"
	wait "$kernel" || rc=$?
	kernel=""
	[ -e "$w/two/file" ] || fail "wrong: the kernel removed files that the guest pointed it to: ${*:2}"
	[ "$(outside)" = "$before" ] || { diff <(echo "$before") <(outside) >&2 || true; fail "wrong: the guest changed files that are not shared: ${*:2}"; }
	{ [ "$rc" != 0 ] && grep -aqF "$why" "$log" && ! grep -aq 'PODOS-BOOT' "$log"; } && return 0
	grep -a '^hostfs: ' "$log" >&2 || tail -n 5 "$log" | cut -c1-200 >&2
	fail "wrong: the kernel started, or did not say '$why': ${*:2}"
}
ends() { # ends LABEL: the guest has passed, and outside is as before
	local rc=0
	wait "$kernel" || rc=$?
	kernel=""
	if [ "$1:$rc" = keep:10 ]; then
		echo "boot check $name: hostfs (keep): skipped: this kernel ends at a reboot, and the launcher gives the words again"
		return 0
	fi
	grep -a '^hostfs: ' "$log" | tr -d '\r' | grep -v 'hostfs: ready' | sed "s/^hostfs: /boot check $name: hostfs ($1): /" || true
	[ "$(outside)" = "$before" ] || { diff <(echo "$before") <(outside) >&2 || true; fail "$1: the guest changed files that are not shared"; }
	if ! grep -aq 'PODOS-BOOT-OK' "$log" || [ "$rc" != 0 ]; then
		grep -a '^hostfs: ' "$log" >/dev/null || tail -n 12 "$log" | cut -c1-200 >&2
		fail "$1: exit $rc"
	fi
}
ready() { # ready WORD: the guest asks for the part of the host
	for _ in $(seq 600); do
		! grep -aq "^hostfs: ready: $1" "$log" || return 0
		kill -0 "$kernel" 2>/dev/null || break
		sleep 0.05
	done
	grep -a '^hostfs: ' "$log" >&2 || tail -n 12 "$log" | cut -c1-200 >&2
	fail "the guest does not come to '$1'"
}
mconsole() { python3 -I "$here/mconsole.py" "$d/uml/hostfs/mconsole" "$1"; }
initrd="initrd=$d/init.cpio.gz"

t0=$SECONDS
for label in plain walk; do
	fresh
	before="$(outside)"
	[ "$label" = plain ] || run=("$d/no-openat2")
	# A reader of the FIFO that the guest makes: only an open for writing ends its wait.
	(while [ ! -p "$w/share/last" ]; do sleep 0.1; done; timeout 15 sh -c 'exec 3<"$1" && : >"$2"' sh "$w/share/last" "$d/fifo-$label") 2>/dev/null &
	reader=$!
	trap 'kill "$reader" 2>/dev/null || true' EXIT
	start "$label" "$initrd" "hostfs=$w/share"
	ends "$label"
	run=()
	sleep 1
	[ ! -e "$d/fifo-$label" ] || fail "$label: the kernel opened a FIFO of the host in place of a file"
	kill "$reader" 2>/dev/null || true
	if [ "$x" = 0 ]; then
		echo "boot check $name: hostfs ($label): attributes: skipped: the file system of $d has no user.*"
	elif [ "$(python3 -I -c 'import os, sys; print(os.getxattr(sys.argv[1], "user.one").decode())' "$w/share/sub/x")" != 1st ]; then
		fail "$label: the host does not have the attribute that the guest set"
	fi
done

# What a guest can write to must not decide what a share is at the next start.
fresh
before="$(outside)"
for why in "" with; do
	run=(${why:+"$d/no-openat2"})
	refused 'symbolic link' "hostfs=$w/planted"
	refused 'symbolic link' "hostfs.two=$w/planted"
done
run=()
refused 'in another one' "hostfs.one=$w/one" "hostfs.two=$w/one/sub"
refused 'in another one' "hostfs.two=$w/one/sub" "hostfs=$w/one"
refused 'in another one' hostfs=/ "hostfs.one=$w/one"
refused 'in another one' "hostfs.one=$w/one" "hostfs.two=$w/one/none/deep"
refused 'in another one' "hostfs.two=$w/one/none" "hostfs=$w/one"
refused 'this is no directory' "hostfs=$w/share" "hostfs.two=$w/one/file"
sets=14
if [ "$(id -u)" != 0 ]; then
	chmod 000 "$w/late"
	refused 'cannot open the directory' "hostfs=$w/share" "hostfs.two=$w/late/deep"
	chmod 755 "$w/late" && sets=15
fi
refused 'the flags are' "hostfs=$w/share,links"
for uml in "$w/share/uml" "$w/share/uml/deep"; do refused 'uml_dir is in this share' "hostfs=$w/share"; done
uml="$d/uml" && mkdir -p "$uml" && ln -s "$w/two" "$uml/hostfs"
refused 'is a symbolic link' "hostfs=$w/share"
rm "$uml/hostfs"
[ ! -e "$w/share/uml" ] || fail "wrong: the kernel made its directory in a share"
echo "boot check $name: hostfs (wrong): the kernel refuses to start with $sets wrong sets of shares"

fresh
before="$(outside)"
start shares "$initrd" "hostfs=$w/share" "hostfs.one=$w/one" "hostfs.two=$w/two"
ready late
mconsole "config hostfs.late=$w/late" >/dev/null || fail "shares: mconsole refuses a new share"
for bad in "bad=$w/one/planted" "bad=$w/one/sub" "bad=$w" "bad=$w/none" "bad=/" "bad=$d/uml/hostfs" "one=$w/tmp"; do
	! mconsole "config hostfs.$bad" >"$d/answer" || fail "shares: mconsole takes hostfs.$bad"
done
ready remove
mconsole "remove hostfs.late" >/dev/null || fail "shares: mconsole does not take a share away"
ends shares

fresh
before="$(outside)"
start keep "$initrd" "hostfs=$w/share" "hostfs.one=$w/one"
ready keep
mconsole "config hostfs.late=$w/late" >/dev/null || fail "keep: mconsole adds a share"
mconsole "remove hostfs.one" >/dev/null && mconsole "remove hostfs." >/dev/null || fail "keep: mconsole takes shares away"
ends keep

fresh
before="$(outside)"
mkdir "$w/share/two" && printf 'not this one' >"$w/share/two/file"
start absent "$initrd" "hostfs=$w/share" "hostfs.one=$w/one" "hostfs.two=$w/none/deep"
ready absent
! mconsole "config hostfs.two=$w/none/deep" >"$d/answer" || fail "absent: mconsole takes a directory that does not exist"
mkdir -p "$w/none/deep" && printf came >"$w/none/deep/file"
mconsole "config hostfs.two=$w/none/deep" >/dev/null || fail "absent: mconsole refuses the directory that came"
ends absent
grep -aq 'hostfs.two: the directory does not exist' "$log" && grep -aq 'a mount of /two: the host has no directory' "$log" || fail "absent: no line in the kernel log"

fresh
before="$(outside)"
run=(env -u HOME) uml=""	# no uml_dir at all: that is in no share
start append "$initrd" "hostfs=$w/share,append"
ends append
run=() uml="$d/uml"
[ "$(tr '\0' . <"$w/share/log")" = onetwothree......... ] || fail "append: the log has '$(tr '\0' . <"$w/share/log")'"

fresh
before="$(outside)"
start owner "$initrd" "hostfs=$w/share" hostfs_owner=1000
ready move
mv "$w/share/sub" "$w/away"
# At its end the kernel removes the files of its own directory, and no others.
mv "$d/uml/hostfs" "$d/uml/old" && ln -s "$w/two" "$d/uml/hostfs"
ends owner
[ -e "$w/two/file" ] || fail "owner: the kernel removed files behind a link in place of its directory"
rm -rf "$d/uml"
[ ! -e "$w/away/after" ] || fail "owner: the guest wrote to a directory that is no longer in DIR"
[ "$(cat "$w/share/host-file")" = changed ] && [ "$(stat -c '%a %u' "$w/share/left")" = "600 $(id -u)" ] && [ ! -e "$w/share/mine2" ] ||
	fail "owner: the host does not have what uid 1000 of the guest did"

if [ "$(id -u)" = 0 ]; then root=(env); elif sudo -n true 2>/dev/null; then root=(sudo -n); else root=(); fi
for as in user root; do
	if [ "$as" = user ]; then
		run=()
	elif [ "${#root[@]}" != 0 ]; then
		run=("${root[@]}")
	elif [ "${HOSTFS_ROOT:-}" = require ]; then
		fail "HOSTFS_ROOT=require, but there is no root and no sudo"
	else
		echo "boot check $name: hostfs (super): as root: skipped: not root, and no sudo"
		continue
	fi
	for special in "" ,special; do
		fresh
		before="$(outside)"
		printf host >"$w/share/host-suid" && chmod 4755 "$w/share/host-suid"
		start super "$initrd" "hostfs=$w/share$special" ${special:+special=1}
		ends super
		[ -n "$special" ] || [ "$(cd "$w/share" && "${run[@]}" find . -type f -perm /6000)" = ./host-suid ] || fail "super: a setuid file is in the share"
		"${run[@]}" rm -rf "$w" "$d/uml"
	done
done
run=()

closed='hostfs: the kernel command line has no hostfs=DIR and no hostfs.NAME=DIR: no directory of the host can be mounted'
fresh
before="$(outside)"
start closed "$initrd"
ends closed
grep -aqF "$closed" "$log" || fail "closed: no line in the kernel log that names the option"
start all "$initrd" hostfs=/
ends all
mkdir "$w/share/dev" && cp "$d/root/init" "$w/share/init"
start root "hostfs=$w/share" root=none rootfstype=hostfs rw init=/init
ends root
[ "$(cat "$w/share/from-root")" = guest ] || fail "root: the host does not have the file that the guest made"
rc=0
{ ulimit -c 0 && env TMPDIR="$d/tmp" timeout -k 10 60 "$image" mem=256M root=none rootfstype=hostfs "rootflags=$w/share" rw init=/init mode=root "${words[@]}" noreboot \
	con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid=hostfs panic=-1 </dev/null >"$d/noroot.log" 2>&1; } 2>/dev/null || rc=$?
{ [ "$rc" != 0 ] && grep -aqF "$closed" "$d/noroot.log" && grep -aq 'Unable to mount root fs' "$d/noroot.log" && ! grep -aq PODOS-BOOT "$d/noroot.log"; } ||
	{ tail -n 12 "$d/noroot.log" | cut -c1-200 >&2; fail "a root file system with no hostfs= (exit $rc)"; }

echo "boot check $name: hostfs: the guest reaches what the host shares, and nothing else ($((SECONDS - t0)) s)${*:+: $*}"
rm -rf "${d:?}"
