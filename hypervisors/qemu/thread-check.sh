#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The end of a guest thread beside a munmap of code (patch 0005).
#
#   hypervisors/qemu/thread-check.sh EMULATOR SOURCE
#
# EMULATOR is the user-mode emulator of the architecture of this host.
# SOURCE is tests/tcg/multiarch of the QEMU source. munmap-pthread.c starts
# and ends 1000 threads while another thread maps, runs and unmaps code. With
# no patch 0005, QEMU used the CPU of an ended thread and stopped in 1 of 5
# runs. The program runs 200 times, 8 at once, and no run may fail. It is not
# for a real CPU: it writes code and does not flush the instruction cache.
# Needs docker (the Alpine image of pin.env), or THREAD_CC (a C compiler that
# links static).
# Exit codes: 0 pass, 1 a run failed, 64 usage.
set -eu
[ "$#" -eq 2 ] || { echo "usage: thread-check.sh EMULATOR SOURCE" >&2; exit 64; }
emu=$1 src=$2
here=$(cd "$(dirname "$0")" && pwd)
. "$here/pin.env"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$src/munmap-pthread.c" "$src/nop_func.h" "$work/"
if [ -n "${THREAD_CC:-}" ]; then
	$THREAD_CC -static -O1 -o "$work/t" "$work/munmap-pthread.c" -lpthread
else
	docker run --rm -v "$work:/w" "$IMAGE" /bin/sh -c "apk add -q gcc musl-dev &&
		gcc -static -O1 -o /w/t /w/munmap-pthread.c -lpthread && chown $(id -u):$(id -g) /w/t"
fi
seq 200 | xargs -P 8 -I{} sh -c 'timeout 120 "$1" "$2" >/dev/null 2>"$3/err.$4" || echo "$?" >"$3/fail.$4"' sh "$emu" "$work/t" "$work" {}
n=$(find "$work" -name 'fail.*' | wc -l)
if [ "$n" != 0 ]; then
	cat "$work"/err.* | sort | uniq -c | head -5 >&2
	echo "thread-check: $n of 200 runs of munmap-pthread failed under ${emu##*/}" >&2
	exit 1
fi
echo "check: ${emu##*/}: 200 runs of munmap-pthread pass"
