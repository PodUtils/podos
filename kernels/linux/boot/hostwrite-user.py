#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""hostwrite-user.py WHAT LOG SHARE ...: the program of the host for hostwrite.sh
(T-230). WHAT is one of:

  log LOG SHARE       after the kill of a guest with mode=log: SHARE/log is the
                      start of what the guest wrote, with no hole, and has at least
                      the bytes that LOG says the host has; each file is whole
  held LOG SHARE      after the kill of a guest with mode=held: SHARE/held has each line
                      that the guest had written 2 s before its last word
  both LOG SHARE      from the line "begins" in LOG on, write to the odd slots of
                      SHARE/both for 5 s in a child, and kill the child at random
                      moments
  both-end LOG SHARE  each slot has what its writer wrote last
  seen LOG SHARE      read SHARE/seen until it has 100 lines: how old is a line
                      when it is here
  order LOG SHARE     read SHARE/order while it grows, until a line ends: there is no
                      hole in it at any moment
  add LOG SHARE       after the line "begins" in LOG, add a line to SHARE/shared, and then make
                      SHARE/added

Exit codes: 0 right, 1 wrong, 64 usage."""
import mmap
import os
import random
import re
import signal
import struct
import sys
import time

SLOT, SLOTS = 64, 8192


def record(n):
    return b"R%08d" % n + bytes([ord("a") + n % 26]) * (n * 7919 % 300) + b"\n"


def log(name, share):
    with open(name, "rb") as f:
        said = f.read()
    with open(share + "/log", "rb") as f:
        have = f.read()
    acks = [int(x) for x in re.findall(rb"ack log (\d+)\r?\n", said)]
    want, n = bytearray(), 0
    while len(want) < len(have):
        want += record(n)
        n += 1
    if have != want[: len(have)]:
        at = next(i for i, (a, b) in enumerate(zip(have, want)) if a != b)
        print("log: other bytes from %d of %d on: %r" % (at, len(have), have[at : at + 20]))
        return 1
    if acks and len(have) < max(acks):
        print("log: %d bytes are here, and the guest knew of %d" % (len(have), max(acks)))
        return 1
    files = {int(x) for x in os.listdir(share + "/f") if x.isdigit()}
    known = [int(x) for x in re.findall(rb"ack file (\d+)\r?\n", said)]
    if not files.issuperset(known):
        print("log: the files %s are not here" % sorted(set(known) - files))
        return 1
    for n in files:
        with open("%s/f/%d" % (share, n), "rb") as f:
            if f.read() != b"".join(record(k) for k in range(n, n + n % 40 + 1)):
                print("log: the file %d is not whole" % n)
                return 1
    print("%d bytes, %d of them known; %d files" % (len(have), max(acks, default=0), len(files)))
    return 0


def held(name, share):
    with open(name, "rb") as f:
        acks = [(int(n), int(ms)) for n, ms in re.findall(rb"ack held (\d+) (\d+)\r?\n", f.read())]
    with open(share + "/held", "rb") as f:
        lines = re.match(rb"(?:\d{15}\n)*", f.read(64 << 20)).group().split(b"\n")[:-1]
    if [int(x) for x in lines] != list(range(len(lines))) or not acks:
        print("held: the lines are not in their order, or the guest wrote nothing")
        return 1
    want = max((n for n, ms in acks if ms < acks[-1][1] - 2000), default=0)
    if len(lines) < want:
        print("held: %d lines are here, and the guest had written %d of them 2 s before the kill" % (len(lines), want))
        return 1
    # A program that waits in write() says nothing in that time, and nothing of it is missing
    print("%d lines missing of %d, which took %d ms" % (max(0, acks[-1][0] - len(lines)), acks[-1][0], acks[-1][1] - acks[0][1]))
    return 0


def begins(name):
    end = time.monotonic() + 60
    while time.monotonic() < end:
        with open(name, "rb") as f:
            if b": begins" in f.read():
                return True
        time.sleep(0.02)
    return False


def slot_of(n):
    return n * 2654435761 % (SLOTS // 2) * 2 + 1


def both(name, share):
    if not begins(name):
        return 1
    done = mmap.mmap(-1, 8)  # the last write that is complete
    end, kills = time.monotonic() + 5, 0
    while time.monotonic() < end:
        pid = os.fork()
        if pid == 0:
            fd, n = os.open(share + "/both", os.O_RDWR), struct.unpack("Q", done[:8])[0]
            while True:
                n += 1
                os.pwrite(fd, struct.pack("Q", n) * (SLOT // 8), slot_of(n) * SLOT)
                done[:8] = struct.pack("Q", n)
        time.sleep(random.uniform(0.01, 0.3))
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        kills += 1
    with open(share + "/host", "w") as f:
        f.write("%d %d" % (struct.unpack("Q", done[:8])[0], kills))
    return 0


def both_end(_name, share):
    with open(share + "/both", "rb") as f:
        have = f.read()
    with open(share + "/want", "rb") as f:
        want = list(struct.unpack("%dQ" % SLOTS, f.read()))
    with open(share + "/host") as f:
        n, kills = map(int, f.read().split())
    for k in range(max(1, n - 4 * SLOTS), n + 1):
        want[slot_of(k)] = k
    bad = 0
    for i in range(SLOTS):
        got = struct.unpack("8Q", have[i * SLOT : (i + 1) * SLOT])
        # the write that a kill stopped can be there or not
        bad += set(got) != {want[i]} and not (i == slot_of(n + 1) and set(got) <= {want[i], n + 1})
    if bad or len(have) != SLOT * SLOTS:
        print("both: %d of %d slots do not have what their writer wrote last; %d bytes" % (bad, SLOTS, len(have)))
        return 1
    print("%d writes and %d kills of the host program" % (n, kills))
    return 0


def seen(_name, share):
    at, worst, end = 0, 0, time.monotonic() + 60
    while at < 100 and time.monotonic() < end:
        try:
            with open(share + "/seen", "rb") as f:
                lines = f.read().split(b"\n")[:-1]
        except FileNotFoundError:
            lines = []
        now = time.time() * 1000
        for line in lines[at:]:
            worst = max(worst, now - int(line))
        at = len(lines)
        time.sleep(0.001)
    print("%d ms" % worst)
    return 0 if at == 100 and worst < 2000 else 1


def order(_name, share):
    good, looks, end = 0, 0, time.monotonic() + 80
    while time.monotonic() < end:
        try:
            with open(share + "/order", "rb") as f:
                f.seek(good)
                data = f.read()
        except FileNotFoundError:
            data = b""
        hole = data.find(b"\0")
        if hole >= 0:
            print("order: a hole at %d, and %d bytes are in the file" % (good + hole, good + len(data)))
            return 1
        good += len(data)
        looks += bool(data)
        if data.endswith(b"\n"):
            print("%d bytes in their order, seen in %d pieces" % (good, looks))
            return 0
        time.sleep(0.0002)
    print("order: no end of the file in 80 s")
    return 1


def add(name, share):
    if not begins(name):
        return 1
    with open(share + "/shared", "a") as f:
        f.write("host\n")
    open(share + "/added", "w").close()
    return 0


def main(argv):
    what = {"log": log, "held": held, "both": both, "both-end": both_end, "seen": seen, "order": order, "add": add}.get(argv[1] if len(argv) == 4 else "")
    if not what:
        print(__doc__, file=sys.stderr)
        return 64
    return what(argv[2], argv[3])


if __name__ == "__main__":
    sys.exit(main(sys.argv))
