#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Validate a complete CPU lookup run before printing its sample medians."""
import re
import statistics
import sys
from pathlib import Path

HEADER = re.compile(r"getcpu: kernel=(\S+) machine=(\S+) glibc=(\S+) rseq_size=(\d+) cpus=(\d+),(\d+)")
ROW = re.compile(r"getcpu: sample round=(\d+) cpu=(\d+) method=(libc|syscall) calls=(\d+) elapsed_ns=(\d+)")


def summarize(text):
    lines = text.splitlines()
    if lines.count("PODOS-GETCPU-PASS") != 1 or "PODOS-GETCPU-FAIL" in lines:
        raise ValueError("missing or conflicting result")
    records = [s for s in lines if s.startswith("getcpu:")]
    if not records or not (header := HEADER.fullmatch(records[0])):
        raise ValueError("missing CPU or C library identity")
    cpus = tuple(map(int, header.groups()[-2:]))
    if cpus[0] == cpus[1] or len(records) != 17:
        raise ValueError("need two distinct CPUs and 16 samples")
    times = {"libc": [], "syscall": []}
    for i, text in enumerate(records[1:]):
        r = i // 2
        wanted = ("libc", "syscall")[(r // 2 + i % 2) % 2]
        m = ROW.fullmatch(text)
        if not m:
            raise ValueError("malformed sample")
        n, cpu, method, calls, ns = m.groups()
        if (int(n), int(cpu), method, int(calls)) != (r + 1, cpus[r % 2], wanted, 8192) or int(ns) <= 0:
            raise ValueError("unexpected round, CPU, method, count or time")
        times[method].append(int(ns) / int(calls))
    return records[0], {k: statistics.median(v) for k, v in times.items()}


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: report.py NATIVE_LOG GUEST_LOG")
    try:
        for label, path in zip(("native", "guest"), sys.argv[1:]):
            identity, times = summarize(Path(path).read_text())
            print(f"{label}: {identity.removeprefix('getcpu: ')}")
            print(f"{label}: median ns/call: libc={times['libc']:.2f} syscall={times['syscall']:.2f}")
    except (OSError, ValueError) as exc:
        sys.exit(f"getcpu report: {exc}")
