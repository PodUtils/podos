#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""hold-file.py LOG FILE SECONDS [keep] [WRITERS]: hold the lock of FILE as a host does that
is slow to write (the checks helddisk and hostjob, T-207).

It waits for a line with ": begins" in LOG. Then for SECONDS four
processes, or WRITERS, write 256 MiB again and again behind the end of FILE. The host holds
the lock of the inode from the start of each write() to its end, so a write of
the guest waits behind them: about 0.1 to 0.3 s for each of them. A part of the file that is written again needs no
more room on the disk. At the end the file has its old size. Not so with "keep":
then the guest still writes to the file, and the caller cuts it later.
Exit codes: 0 done, 1 no such line in 60 s, 64 usage."""
import mmap
import os
import sys
import time


def main():
    keep = sys.argv[4:5] == ["keep"]
    more = sys.argv[5 if keep else 4 :]
    if len(sys.argv) < 4 or len(more) > 1 or not all(x.isdigit() for x in more):
        print(__doc__, file=sys.stderr)
        return 64
    log, name, seconds = sys.argv[1], sys.argv[2], float(sys.argv[3])
    end = time.monotonic() + 60
    while time.monotonic() < end:
        with open(log, "rb") as f:
            if b": begins" in f.read():
                break
        time.sleep(0.1)
    else:
        return 1
    size = os.stat(name).st_size
    data = memoryview(mmap.mmap(-1, 256 << 20))
    end = time.monotonic() + seconds
    children = []
    for _ in range(int(more[0]) if more else 4):
        pid = os.fork()
        if pid == 0:
            fd = os.open(name, os.O_WRONLY)
            while time.monotonic() < end:
                os.pwrite(fd, data, size + (1 << 30))
            os._exit(0)
        children.append(pid)
    for pid in children:
        os.waitpid(pid, 0)
    if not keep:
        os.truncate(name, size)
    return 0


if __name__ == "__main__":
    sys.exit(main())
