#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""host-memory.py PROGRAM LIMIT_MIB: what a machine of uml-inproc takes from its
host while it runs: its memory file and the private memory of its processes.

It samples until no process runs PROGRAM, and prints the most that it saw.
Exit codes: 0 never more than LIMIT_MIB, 1 more, 2 nothing seen, 64 usage.
"""
import glob
import os
import re
import sys
import time


def sample(want):
    files, private, seen = {}, 0, False
    for p in glob.glob("/proc/[0-9]*"):
        try:
            exe = os.stat(f"{p}/exe")
            if (exe.st_dev, exe.st_ino) != (want.st_dev, want.st_ino):
                continue
            seen = True
            with open(f"{p}/smaps_rollup") as f:
                private += int(re.search(r"Pss_Anon:\s+(\d+)", f.read())[1])
            for fd in glob.glob(f"{p}/fd/*"):
                # The memory file has no name any more. A disk of the guest has one.
                if os.readlink(fd).startswith("/") and os.readlink(fd).endswith("(deleted)"):
                    s = os.stat(fd)
                    files[(s.st_dev, s.st_ino)] = s.st_blocks // 2
        except (OSError, TypeError):
            continue
    return seen, sum(files.values()) // 1024, private // 1024


def main():
    if len(sys.argv) != 3:
        print("usage: host-memory.py PROGRAM LIMIT_MIB", file=sys.stderr)
        return 64
    want, most, began = os.stat(sys.argv[1]), (0, 0, 0), time.time()
    while True:
        seen, held, private = sample(want)
        most = max(most, (held + private, held, private))
        if not seen and (most[0] or time.time() - began > 20):
            break
        time.sleep(0.05)
    print(f"at most {most[0]} MiB: {most[1]} in the memory file and {most[2]} private")
    return 2 if not most[0] else 1 if most[0] > int(sys.argv[2]) else 0


if __name__ == "__main__":
    sys.exit(main())
