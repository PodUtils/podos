#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# A host that gives a guest of uml-inproc very little time (T-208).
#
#   kernels/linux/boot/quota.sh IMAGE WORKDIR ZIG [SECONDS]
#
# The guest computes on its CPUs. After its boot the host lowers cpu.max of its
# cgroup to 5 % of one CPU for SECONDS (default 60), and then lifts it. The kernel
# has a watcher that ends a guest whose CPU stands still (um.stuck_end=15 here).
# A guest that only gets no time is healthy: it goes on, and its programs end well.
# It needs cgroup v2 and sudo with no password: QUOTA=require makes a host without
# them a failure, else it is skipped.
# Exit codes: 0 pass or skipped, 1 fail, 64 usage.
set -euo pipefail
[ $# -ge 3 ] || { echo "usage: $0 IMAGE WORKDIR ZIG [SECONDS]" >&2; exit 64; }
image="$(realpath "$1")" dir="$2/quota" zig="$3" secs="${4:-60}"
here="$(cd "$(dirname "$0")" && pwd)"
fail() { echo "quota: fail: $*" >&2; exit 1; }
cg="/sys/fs/cgroup/podos-quota-$$"
no=""
[ -f /sys/fs/cgroup/cgroup.controllers ] || no="no cgroup v2"
[ -n "$no" ] || sudo -n true 2>/dev/null || no="no sudo"
[ -n "$no" ] || { sudo -n sh -c "echo +cpu >/sys/fs/cgroup/cgroup.subtree_control && mkdir '$cg' && test -f '$cg/cpu.max'" 2>/dev/null || no="no cpu.max"; }
if [ -n "$no" ]; then
	[ "${QUOTA:-}" != require ] || fail "$no"
	echo "quota: skipped: $no"
	exit 0
fi
rm -rf "$dir" && mkdir -p "$dir/root" "$dir/run" "$dir/tmp"
dir="$(realpath "$dir")"
end() {
	sudo -n sh -c "echo 1 >'$cg/cgroup.kill'; for i in 1 2 3 4 5 6 7 8 9 10; do rmdir '$cg' 2>/dev/null && break; sleep 0.2; done" || true
}
trap end EXIT
. "$here/initsrc.sh"
# shellcheck disable=SC2154 # initsrc.sh sets init_src.
"$zig" cc -target x86_64-linux-musl -static -Os -o "$dir/root/init" "${init_src[@]}"
printf '%s\n' "idle 1" "preempt $((secs + 15))" >"$dir/root/checks"
(cd "$dir/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet -R 0:0) | gzip -9n >"$dir/init.cpio.gz"
cp "$image" "$dir/linux" && chmod 755 "$dir/linux"
log="$dir/console.log" rc=0
: >"$log"
# The shell goes into the cgroup first, so that each process of the guest starts there.
# shellcheck disable=SC2024 # the log is a file of the user
sudo -n sh -c 'echo $$ >"$1/cgroup.procs" && shift && exec "$@"' sh "$cg" setpriv --reuid "$(id -u)" --regid "$(id -g)" --clear-groups \
	env -i PATH=/usr/bin:/bin HOME="$dir/run" TMPDIR="$dir/tmp" timeout -k 5 "$((secs + 120))" "$dir/linux" mem=512M ncpus=2 um.stuck_end=15 \
	initrd="$dir/init.cpio.gz" con0=fd:0,fd:1 con=null uml_dir="$dir/run" umid=quota panic=-1 </dev/null >"$log" 2>&1 &
k=$!
for _ in $(seq 300); do ! grep -aq 'podos-boot: idle' "$log" || break; sleep 0.1; done
grep -aq 'podos-boot: idle' "$log" || { tail -n 5 "$log" >&2; fail "the guest did not start"; }
before="$(sed -n 's/^usage_usec //p' "$cg/cpu.stat")"
sudo -n sh -c "echo '5000 100000' >'$cg/cpu.max'"
sleep "$secs"
after="$(sed -n 's/^usage_usec //p' "$cg/cpu.stat")"
sudo -n sh -c "echo max >'$cg/cpu.max'"
wait "$k" || rc=$?
grep -a '^um: the host holds\|^um: guest CPU\|stood still' "$log" | sed -n 1,6p || true
took=$(((after - before) / (secs * 1000)))	# us in so many s: thousandths of one CPU
[ "$took" -le 100 ] || fail "the quota did not hold: $took thousandths of a CPU: this shows nothing"
[ "$rc" = 0 ] && grep -aq 'PODOS-BOOT-OK' "$log" || { tail -n 8 "$log" | cut -c1-200 >&2; fail "exit $rc after $secs s with 5 % of a CPU"; }
echo "quota: $secs s with $took thousandths of one CPU, um.stuck_end=15: the guest goes on, $(grep -a -m1 'podos-boot: preempt' "$log" | sed 's/.*preempt: //')"
