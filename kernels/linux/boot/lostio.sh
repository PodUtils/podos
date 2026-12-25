#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# No event of a file of the host gets lost (T-241, patch 0175). The handler of SIGIO can
# run inside itself, and the inner run wrote over the events of the outer one. Each event
# comes one time, so a frame that lay in the socket stayed there until the next one came
# (lostio-init.c). The peers of two interfaces flood the guest here, a program writes to
# a hostfs share, and the third interface has requests and replies only.
#
#   kernels/linux/boot/lostio.sh NAME IMAGE WORKDIR ZIG [WORD ...]
#
# NAME is a label for the lines. The WORDs go to the kernel. LOSTIO_S: the seconds
# (default 25). One green run does not prove that the fault is absent: 7 of 16 runs on
# kernels without the patch found it. A flood with no pause finds it more often, but on a
# slow host a guest with one CPU then runs no program at all. For a proof: some minutes.
# Exit codes: 0 pass, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 NAME IMAGE WORKDIR ZIG [WORD ...]" >&2; exit 64; }
name="$1" image="$(realpath "$2")" zig="$4" secs="${LOSTIO_S:-25}"
mkdir -p "$3/lostio"
d="$(realpath "$3/lostio")"
shift 4
here="$(cd "$(dirname "$0")" && pwd)"
rm -rf "${d:?}" && mkdir -p "$d/root" "$d/tmp" "$d/share"
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Werror -o "$d/root/init" "$here/lostio-init.c"
(cd "$d/root" && echo init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
# A socket has a short name: the path of the work directory can be longer than 107 bytes.
s="$(mktemp -d /tmp/podos-lostio.XXXXXX)" peers=()
trap 'kill "${peers[@]}" 2>/dev/null || true; rm -rf "$s"' EXIT
for i in flood:0 flood:1 echo:2; do
	python3 -I "$here/lostio.py" "${i%:*}" "$s/${i#*:}" "$secs" &
	peers+=($!)
done
for _ in $(seq 100); do [ ! -S "$s/0" ] || [ ! -S "$s/1" ] || [ ! -S "$s/2" ] || break; sleep 0.1; done
rc=0
env TMPDIR="$d/tmp" timeout -k 10 $((secs + 80)) "$image" mem=256M "$@" "hostfs.lostio=$d/share" "lostio=$secs" \
	"vec0:transport=bess,dst=$s/0,mac=5a:94:ef:e4:0c:e0" "vec1:transport=bess,dst=$s/1,mac=5a:94:ef:e4:0c:e1" \
	"vec2:transport=bess,dst=$s/2,mac=5a:94:ef:e4:0c:e2" "initrd=$d/init.cpio.gz" con0=fd:0,fd:1 con=null \
	"uml_dir=$d/uml" umid=lostio panic=-1 </dev/null >"$d/log" 2>&1 || rc=$?
line="$(tr -d '\r' <"$d/log" | grep -aE '^lostio: (pass|fail)' | sed -n 1p || true)"
if [ -z "$line" ]; then
	# The flood has ended by now, so this is no guest that gets no CPU: it hangs, or it died.
	tail -n 8 "$d/log" | cut -c1-200 >&2
	line="lostio: fail: the guest gave no result in $((secs + 80)) s (exit $rc)"
fi
echo "boot check $name: $line"
case "$line" in
"lostio: pass "*) ;;
*) echo "boot check $name: fail: $line" >&2; exit 1 ;;
esac
