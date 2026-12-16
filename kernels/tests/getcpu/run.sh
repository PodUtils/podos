#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Run one static glibc probe on this host and on a trusted local UML-SMP kernel.
set -euo pipefail
if (( $# != 2 )); then echo 'usage: run.sh UML_SMP_KERNEL NEW_OUTPUT_DIRECTORY' >&2; exit 64; fi
umask 077
here=$(cd "$(dirname "$0")" && pwd)
kernel=$(realpath "$1")
[[ -f "$kernel" && -x "$kernel" ]] || { echo 'getcpu: need an executable UML kernel' >&2; exit 1; }
mkdir -- "$2"
out=$(cd "$2" && pwd)
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd)
trap 'rm -rf -- "$tmp"' EXIT
# Do not run silently against a dynamic libc, a different executable in the
# guest, or a library without registration-size metadata.
cc -std=c11 -O2 -Wall -Wextra -Werror -static "$here/probe.c" -o "$tmp/init"
cc -std=c11 -O2 -Wall -Wextra -Werror -static "$here/probe.c" "$here/stale.c" \
    -Wl,--wrap=sched_getcpu -o "$tmp/stale"
sha256sum "$kernel" "$tmp/init" | awk '{print $1}' > "$out/kernel-and-probe.sha256"
timeout -k 3 30 "$tmp/init" > "$out/native.log"
# The raw system call still works. The cached libc result must fail only
# after the first real migration, not for a missing tool or a timeout.
rc=0
timeout -k 3 30 "$tmp/stale" > "$out/stale.log" 2>&1 || rc=$?
[[ $rc == 1 ]] && grep -q 'libc: expected CPU .* (wrong CPU)' "$out/stale.log" &&
    grep -qx 'PODOS-GETCPU-FAIL' "$out/stale.log" || { echo 'getcpu: stale CPU control did not fail as expected' >&2; exit 1; }
(cd "$tmp"; printf '%s\n' init | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -n > "$tmp/init.cpio.gz"
boot() {
    mkdir -p "$tmp/$1/tmp" "$tmp/$1/uml"
    (cd "$tmp/$1"; TMPDIR="$PWD/tmp" timeout -k 5 90 "$kernel" "ncpus=$1" mem=128M seccomp=on \
        "uml_dir=$PWD/uml" umid=probe "initrd=$tmp/init.cpio.gz" PODOS_GETCPU_INIT=1 \
        con0=fd:0,fd:1 con=null panic=1 </dev/null) > "$out/guest-$1.log" 2>&1 || {
        tail -n 30 "$out/guest-$1.log" >&2; return 1;
    }
    tr -d '\r' < "$out/guest-$1.log" > "$tmp/$1/console"
    grep -qx "UML userspace mode: seccomp, ncpus $1" "$tmp/$1/console"
    grep -qx 'reboot: Power down' "$tmp/$1/console"
}
boot 1
grep -qx 'getcpu: need two allowed CPUs' "$tmp/1/console"
grep -qx 'PODOS-GETCPU-FAIL' "$tmp/1/console"
if grep -qx 'PODOS-GETCPU-PASS' "$tmp/1/console"; then echo 'getcpu: one-CPU boot passed' >&2; exit 1; fi
boot 2
python3 -I "$here/report.py" "$out/native.log" "$tmp/2/console" | tee "$out/summary.txt"
