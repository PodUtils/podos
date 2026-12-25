#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Small commits, as a database makes them (diskspeed.sh, T-221).

diskspeed.py DIR SECONDS            in the guest: a line "SPEED NAME xPROCESSES RATE" for each load
diskspeed.py --medians RAW KERNEL... the medians of these lines, each with its kernel before it
"""
import mmap
import multiprocessing as mp
import os
import sqlite3
import statistics
import sys
import time


def commit4k(path, secs, q):
    fd = os.open(path, os.O_RDWR | os.O_CREAT)
    os.pwrite(fd, b"x" * (64 << 20), 0)
    os.fsync(fd)
    n, end = 0, time.time() + secs
    while time.time() < end:
        os.pwrite(fd, os.urandom(4096), (n % 16000) * 4096)
        os.fdatasync(fd)
        n += 1
    q.put(n / secs)


def sqlite(path, secs, q):
    c = sqlite3.connect(path)
    c.execute("create table t(a,b)")
    c.commit()
    n, end = 0, time.time() + secs
    while time.time() < end:
        c.execute("insert into t values(?,?)", (n, "y" * 100))
        c.commit()
        n += 1
    q.put(n / secs)


def direct(path, secs, q):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_DIRECT)
    page = mmap.mmap(-1, 4096)
    os.ftruncate(fd, 64 << 20)
    n, end = 0, time.time() + secs
    while time.time() < end:
        os.pwrite(fd, page, (n * 7919 % 16000) * 4096)
        n += 1
    q.put(n / secs)


def measure(where, secs):
    for name, load in (("4k+fdatasync", commit4k), ("sqlite", sqlite), ("direct4k", direct)):
        for k in (1, 4):
            q = mp.Queue()
            paths = [f"{where}/{name}.{i}" for i in range(k)]
            procs = [mp.Process(target=load, args=(p, secs, q)) for p in paths]
            for p in procs:
                p.start()
            rate = sum(q.get() for _ in procs)
            for p in procs:
                p.join()
            for p in paths:
                os.unlink(p)
            print(f"SPEED {name} x{k} {rate:.0f}", flush=True)


def medians(raw, kernels):
    rates = {}
    with open(raw, encoding="utf-8") as f:
        for line in f:
            kernel, name, k, rate = line.split()
            rates.setdefault(f"{name} {k}", {}).setdefault(kernel, []).append(float(rate))
    for load, of in rates.items():
        first = statistics.median(of[kernels[0]])
        print(f"{load:16}", "  ".join(
            f"{os.path.basename(k)} {statistics.median(of[k]):.0f}/s ({statistics.median(of[k]) / first:.2f})" for k in kernels))


if __name__ == "__main__":
    if len(sys.argv) > 3 and sys.argv[1] == "--medians":
        medians(sys.argv[2], sys.argv[3:])
    elif len(sys.argv) == 3:
        measure(sys.argv[1], float(sys.argv[2]))
    else:
        print(__doc__, file=sys.stderr)
        sys.exit(64)
