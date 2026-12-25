#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""A host that makes no more threads and processes for a guest (T-099, T-209).

limit-procs.py LOG LINUX [blink|kill]

Waits until LOG has the line "podos-boot: turns: ready". Then it sets the soft
limit of processes (ulimit -u) to 1 for each process that runs LINUX, so the host
refuses each new one, until LOG has "podos-boot: turns: over". blink: the limit
goes and comes back each 20 ms. kill: it stays, and the host ends each process of the guest
once, but not the first one and the one from which all others come. The guest has no
process left then and gets none. root has no such limit: the guest must not run as root.
Exit codes: 0 done, 1 no guest or no line, 64 usage.
"""
import os
import resource
import signal
import sys
import time


def pids(linux):
    found = []
    for name in os.listdir("/proc"):
        if name.isdigit():
            try:
                with open(f"/proc/{name}/cmdline", "rb") as f:
                    if f.read().split(b"\0")[0] == linux.encode():
                        found.append(int(name))
            except OSError:
                pass
    return found


def started(pid):
    try:
        with open(f"/proc/{pid}/stat", "rb") as f:
            return int(f.read().rsplit(b")", 1)[1].split()[19]), pid
    except OSError:
        return 1 << 62, pid


def limit(linux, soft):
    n = 0
    for pid in pids(linux):
        try:
            hard = resource.prlimit(pid, resource.RLIMIT_NPROC)[1]
            resource.prlimit(pid, resource.RLIMIT_NPROC, (hard if soft is None else soft, hard))
            n += 1
        except (OSError, ValueError):
            pass
    return n


def has(log, line):
    with open(log, "rb") as f:
        return line in f.read()


def main():
    if len(sys.argv) not in (3, 4):
        print(__doc__, file=sys.stderr)
        return 64
    log, linux, how = sys.argv[1], sys.argv[2], "".join(sys.argv[3:])
    if how not in ("", "blink", "kill"):
        print(__doc__, file=sys.stderr)
        return 64
    end = time.monotonic() + 60
    while not has(log, b"podos-boot: turns: ready"):
        if time.monotonic() > end:
            return 1
        time.sleep(0.1)
    if not limit(linux, 1):
        return 1
    if how == "kill":
        # by their age: the first process makes the other one before all programs
        for pid in sorted(pids(linux), key=started)[2:]:
            os.kill(pid, signal.SIGKILL)
        return 0
    end = time.monotonic() + 120
    while pids(linux) and not has(log, b"podos-boot: turns: over") and time.monotonic() < end:
        if how == "blink":
            time.sleep(0.02)
            limit(linux, None)
            time.sleep(0.02)
        else:
            time.sleep(0.2)
        limit(linux, 1)     # also those that were made meanwhile
    limit(linux, None)
    return 0


if __name__ == "__main__":
    sys.exit(main())
