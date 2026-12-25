#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""A host that makes no more threads and processes for a guest (T-099, T-209).

limit-procs.py LOG LINUX [blink]

Waits until LOG has the line "podos-boot: turns: ready". Then it sets the soft
limit of processes (ulimit -u) to 1 for each process that runs LINUX, so the host
refuses each new one, until LOG has "podos-boot: turns: over". blink: the limit
goes and comes back each 20 ms. root has no such limit: the guest must not run as root.
Exit codes: 0 done, 1 no guest or no line, 64 usage.
"""
import os
import resource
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
    log, linux, blink = sys.argv[1], sys.argv[2], len(sys.argv) == 4
    end = time.monotonic() + 60
    while not has(log, b"podos-boot: turns: ready"):
        if time.monotonic() > end:
            return 1
        time.sleep(0.1)
    if not limit(linux, 1):
        return 1
    end = time.monotonic() + 120
    while pids(linux) and not has(log, b"podos-boot: turns: over") and time.monotonic() < end:
        if blink:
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
