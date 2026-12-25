#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# What the memory guard of uml-inproc costs: the same work in guests of two or
# more kernels, in turn, on a quiet host. The root of the guest is that of the
# host (hostfs, only to read), so the host needs cc, make, python3 and tar.
#
#   kernels/linux/boot/guard-cost.sh WORKDIR SOURCES.tar.gz ROUNDS KERNEL...
#
# SOURCES: the release of zstd, whose lib/ is the build. One line for each
# number: the kernel, the work, the median of the rounds and all rounds, in ms
# (fork, exec and ps, which is one read of /proc/PID/stat: us for each).
# KERNEL,WORD[,WORD]: with these words on its command line.
# COST_WORK: only these works, for example "fork exec".
# Exit codes: 0 done, 1 a guest failed, 64 usage.
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: $0 WORKDIR SOURCES.tar.gz ROUNDS KERNEL..." >&2; exit 64; }
mkdir -p "$1" && dir="$(realpath "$1")" src="$(realpath "$2")" rounds="$3"
shift 3
truncate -s 8G "$dir/disk.img"
works="${COST_WORK:-fork exec build read-disk read-again files ps}"
cat >"$dir/work.py" <<'P'
import os, subprocess, sys, time


def took(name, scale, f, n=1):
    if name not in sys.argv[1:]:
        return
    t = time.monotonic()
    f()
    print(f"cost: {name} {(time.monotonic() - t) * scale / n:.1f}", flush=True)


def forks():
    for _ in range(3000):
        p = os.fork()
        if not p:
            os._exit(0)
        os.waitpid(p, 0)


def execs():
    for _ in range(3000):
        os.waitpid(os.posix_spawn("/bin/true", ["true"], {}), 0)


def read(mb, times=1):
    for _ in range(times):
        with open("/dev/ubda", "rb", buffering=0) as f:
            for _ in range(mb):
                f.read(1 << 20)


def make():
    subprocess.run(["make", "-s", "-C", "/tmp/z/lib", "-j4", "libzstd.a", "CFLAGS=-O1 -w"], check=True, stdout=subprocess.DEVNULL)


def files():
    for r in range(3):
        for i in range(20000):
            with open(f"/tmp/f{i % 5000}", "w") as f:
                f.write("x" * 8192)


def ps():
    for _ in range(20):
        for p in crowd:
            with open(f"/proc/{p.pid}/stat") as f:
                f.read()


took("fork", 1e6, forks, 3000)
took("exec", 1e6, execs, 3000)
took("build", 1e3, make)
took("read-disk", 1e3, lambda: read(3000))
took("read-again", 1e3, lambda: read(1500, 6))
took("files", 1e3, files)
crowd = [subprocess.Popen(["sleep", "99"]) for _ in range(200)] if "ps" in sys.argv else []
took("ps", 1e6, ps, 4000)
for p in crowd:
    p.kill()
P
cat >"$dir/init" <<P
#!/bin/sh
export PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/tmp
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev; mount -t tmpfs tmp /tmp
mkdir /tmp/z && tar xzf "$src" -C /tmp/z --strip-components 1 && python3 "$dir/work.py" $works && echo "cost: done"
grep looks /proc/inproc_memory
echo o >/proc/sysrq-trigger; sleep 9
P
chmod 755 "$dir/init"
bad=0
for r in $(seq "$rounds"); do
	order=("$@")
	# each second round the other way round: who comes later is not always the same
	[ $((r % 2)) = 1 ] || mapfile -t order < <(printf '%s\n' "$@" | tac)
	for k in "${order[@]}"; do
		n="$(basename "$k")" run="/tmp/guard-cost.$$"
		IFS=, read -ra words <<<"$k"
		mkdir -p "$run"
		TMPDIR=/dev/shm timeout -k 5 400 "${words[0]}" "${words[@]:1}" mem=4G ncpus=4 root=none rootfstype=hostfs hostfs=/ ro init="$dir/init" ubd0r="$dir/disk.img" \
			con=null con0=null,fd:1 uml_dir="$run" umid=cost panic=-1 </dev/null >"$dir/$n-$r.log" 2>&1 || true
		rm -rf "$run"
		grep -aq 'cost: done' "$dir/$n-$r.log" || { echo "guard-cost: $n, round $r: the guest failed"; tail -n 15 "$dir/$n-$r.log"; bad=1; }
	done
done
for w in $works; do
	for k in "$@"; do
		n="$(basename "$k")"
		all="$(tr -d '\r' <<<"$(cat "$dir/$n"-[0-9]*.log)" | sed -n "s/.*cost: $w \([0-9.]*\)$/\1/p" | sort -n | paste -sd' ')"
		echo "guard-cost: $w $n median $(tr ' ' '\n' <<<"$all" | sed -n "$(((rounds + 1) / 2))p") of $all"
	done
done
exit $bad
