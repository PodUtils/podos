#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""hostwrite-user.py add LOG SHARE: the program of the host for hostwrite.sh. After
the line "begins" in LOG it adds a line to SHARE/shared, a file that a program of the
guest has open, moves SHARE/out to the directory above, and then makes SHARE/added. Exit codes: 0 done, 1 no such line in 60 s, 64 usage."""
import os
import sys
import time


def begins(name):
    end = time.monotonic() + 60
    while time.monotonic() < end:
        with open(name, "rb") as f:
            if b": begins" in f.read():
                return True
        time.sleep(0.02)
    return False


def main(argv):
    if len(argv) != 4 or argv[1] != "add":
        print(__doc__, file=sys.stderr)
        return 64
    if not begins(argv[2]):
        return 1
    with open(argv[3] + "/shared", "a") as f:
        f.write("host\n")
    os.rename(argv[3] + "/out", argv[3] + "/../out")
    open(argv[3] + "/added", "w").close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
