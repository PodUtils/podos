#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""limit-file.py LOG KERNEL BYTES [WORD]: the host refuses writes of the program KERNEL
behind BYTES of a file, as a bad or a full disk does (the check diskerror,
T-207, and with WORD the check hostwrite, T-230).

It waits for the line "diskerror: begins" in LOG and sets RLIMIT_FSIZE of the
first process whose program is KERNEL. A write over the limit is short, and one
behind it fails with EFBIG. The limit goes when the guest has printed its
counts. With WORD the lines are "WORD: begins" and "WORD: ends". Exit codes: 0 done, 1 no such line or process in 60 s, 64 usage."""
import glob
import os
import resource
import sys
import time


def wait_for(log, words):
    end = time.monotonic() + 60
    while time.monotonic() < end:
        with open(log, "rb") as f:
            if words in f.read():
                return True
        time.sleep(0.1)
    return False


def first_process(kernel):
    """The kernel's own process: the one whose parent is another program."""
    found = {}
    for exe in glob.glob("/proc/[0-9]*/exe"):
        try:
            if os.readlink(exe) == kernel:
                with open(os.path.dirname(exe) + "/stat") as f:
                    found[int(exe.split("/")[2])] = int(f.read().rsplit(")", 1)[1].split()[1])
        except OSError:
            continue
    first = [pid for pid, parent in found.items() if parent not in found]
    return first[0] if len(first) == 1 else None


def main():
    if len(sys.argv) not in (4, 5):
        print(__doc__, file=sys.stderr)
        return 64
    log, kernel, size = sys.argv[1], os.path.realpath(sys.argv[2]), int(sys.argv[3])
    begins, ends = b"diskerror: begins", b"diskerror: of 100 each"
    if len(sys.argv) == 5:
        begins, ends = (("%s: %s" % (sys.argv[4], w)).encode() for w in ("begins", "ends"))
    if not wait_for(log, begins):
        return 1
    pid = first_process(kernel)
    if pid is None:
        return 1
    old = resource.prlimit(pid, resource.RLIMIT_FSIZE)
    resource.prlimit(pid, resource.RLIMIT_FSIZE, (size, old[1]))
    done = wait_for(log, ends)
    resource.prlimit(pid, resource.RLIMIT_FSIZE, old)
    return 0 if done else 1


if __name__ == "__main__":
    sys.exit(main())
