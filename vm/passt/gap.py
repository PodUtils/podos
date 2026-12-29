#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The case "gap" of check.py: data of the guest that comes in another order, not at all,
or while the socket of the host is full (patch 0015).

    gap.py PASST [SEED]

  lost     two gaps, each with 20 segments after it: each one gets three repeated ACKs, as
           Linux wants before it sends again, and the missing segment alone closes it
  late     the same, and the segments come in the opposite order: nothing is sent again
  both     the missing data and what passt has kept come again in one segment, on 16
           connections: passt forgets what it kept, and the 17th finds room. Else the old
           data went to the server 4 GiB later, when the numbers came round
  full     a guest that fills the window while the server reads nothing: bytes up to the
           edge reach the server, bytes past it are dropped, and the stream continues once
           the server reads
  random   16 connections, for each one segments in a random order, some lost at first,
           some two times, some that overlap, and with numbers that go over 2^32. The
           server compares each byte
  many     20 connections with a gap at the same time, more than passt keeps data for: what
           it does not keep is sent again, and each byte is right
Exit codes: 0 it passes, 1 it fails, 64 usage.
"""

import os
import random
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check  # noqa: E402
import guest6  # noqa: E402
import slow  # noqa: E402

MSS = 61440
DATA = random.Random(1).randbytes(24 << 20)


def acks(u, seconds):
    """All ACKs of this time: (number, window)."""
    got, end = [], time.time() + seconds
    while (left := end - time.time()) > 0:
        u.hear(left)
        if not u.quiet:
            got.append((u.acked, u.window))
    return got


def repeated(got):
    """The longest run of ACKs that are the same, without the first."""
    best = run = 0
    for a, b in zip(got, got[1:]):
        run = run + 1 if a == b else 0
        best = max(best, run)
    return best


def send(u, a, b):
    """The bytes a to b, whatever the window says."""
    u.send(DATA[a:b], a)


def until(u, n, seconds=3):
    """Wait for the ACK of n bytes."""
    end = time.time() + seconds
    while u.acked < n and time.time() < end:
        u.hear(0.2)
    return u.acked == n


def right(u, n):
    """Has the server exactly the first n bytes?"""
    got, end = getattr(u, "got", bytearray()), time.time() + 5
    u.got = got
    u.server.setblocking(False)
    while len(got) < n and time.time() < end:
        try:
            got += u.server.recv(1 << 20)
        except BlockingIOError:
            time.sleep(0.01)
    return got == DATA[:n]


def open_window(u, want):
    """Fill the send buffer and drain it until passt advertises at least want bytes."""
    at = u.acked
    deadline = time.time() + 10
    while u.window < want and time.time() < deadline and at + MSS <= len(DATA):
        while u.window >= MSS and at + MSS <= len(DATA):
            while at + MSS <= u.limit and at + MSS <= len(DATA):
                send(u, at, at + MSS)
                at += MSS
            u.hear(0.15)
            if u.quiet:
                break
        if not right(u, at) or not until(u, at, 3):
            check.need(False, f"gap: open_window: ACK {u.acked} != {at}")
        end = time.time() + 1.0
        while u.window < want and time.time() < end:
            u.hear(0.1)
            if u.quiet and u.window >= MSS:
                break
    check.need(u.window >= want, f"gap: open_window: window {u.window} < {want}") if u.window < want else None
    return at


def lost(g):
    u = slow.Upload(g, 4700, MSS)
    at = open_window(u, 22 * MSS)
    for k in range(2):
        send(u, at, at + MSS)
        until(u, at + MSS)
        for n in range(2, 22):
            send(u, at + n * MSS, at + (n + 1) * MSS)
        got = [a for a in acks(u, 0.5) if a[0] == at + MSS]
        check.need(3 <= repeated(got) <= 4 and len(got) <= 6, f"gap: lost: gap {k + 1}: {repeated(got)} repeated ACKs, after 20 segments")
        send(u, at + MSS, at + 2 * MSS)
        at += 22 * MSS
        check.need(until(u, at) and right(u, at), f"gap: lost: gap {k + 1}: the missing segment gives the ACK for all {at} bytes, and each byte is right")


def late(g):
    u = slow.Upload(g, 4701, MSS)
    at = open_window(u, 20 * MSS)
    for n in reversed(range(20)):
        send(u, at + n * MSS, at + (n + 1) * MSS)
    check.need(until(u, at + 20 * MSS) and right(u, at + 20 * MSS), "gap: late: 20 segments in the opposite order: each byte is right")


def both(g):
    for k in range(17):
        u = slow.Upload(g, 4760 + k, MSS)
        send(u, 1000, 2000)
        u.hear(1)  # the ACK for the gap: passt has it now, and not both in one batch
        send(u, 0, 2000 if k < 16 else 1000)
        if not until(u, 2000, 1) or not right(u, 2000):
            check.need(False, f"gap: both: connection {k + 1}: the ACK is {u.acked} and not 2000")
    check.need(True, "gap: both: kept data that comes again takes no room")


def full(g):
    u = slow.Upload(g, 4702, MSS)
    at = 0
    while u.window >= MSS and at + MSS <= len(DATA):
        while at + MSS <= u.limit:
            send(u, at, at + MSS)
            at += MSS
        u.hear(0.2)
        if u.quiet:
            break
    acks(u, 0.2)
    # Send one segment past the advertised edge: passt must drop it.
    over = u.limit + 4096
    send(u, over, over + 1024)
    acks(u, 0.15)
    check.need(u.window < MSS and right(u, at) and until(u, at),
               f"gap: full: filled to window {u.window}, took {u.acked} of {at} bytes, and dropped bytes past the edge")
    # Once the server has read, the window opens and the next segment arrives cleanly.
    end = time.time() + 1.5
    while u.window < MSS and time.time() < end:
        u.hear(0.2)
    send(u, at, at + MSS)
    check.need(until(u, at + MSS) and right(u, at + MSS),
               "gap: full: stream resumes after the window opens, each byte right")


def mixed(g, sport, r, mss):
    """One connection with random trouble. Returns how many segments were sent again."""
    u, again = slow.Upload(g, sport, mss, r.choice((1000, 2**32 - r.randrange(4 << 20)))), 0
    total = r.randrange(40, 160) * mss + r.randrange(mss)
    while u.acked < total:
        base = u.acked
        edge = min(total, base + max(u.window, mss))
        cut = sorted({base, edge, *(min(edge, base + k * mss) for k in range((edge - base) // mss + 1))})
        parts = list(zip(cut, cut[1:]))
        for _ in range(r.randrange(4)):  # some that overlap
            a = r.randrange(base, edge)
            parts.append((a, min(edge, a + r.randrange(1, mss + 1))))
        parts += r.sample(parts, min(len(parts), r.randrange(3)))
        if r.random() < 0.8:
            r.shuffle(parts)
        for a, b in parts:
            if r.random() > 0.05:
                send(u, a, b)
        if r.random() < 0.7:
            right(u, base)  # the server reads now and then
        for _ in range(50):
            u.hear(0.02)
            if u.quiet or u.acked >= edge:
                break
        if u.acked < edge:
            again += 1
            send(u, u.acked, min(edge, u.acked + mss))
            until(u, edge, 0.2)
            if u.acked == base:
                right(u, base)
    return right(u, total), total, again


def main(argv):
    if len(argv) not in (2, 3):
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    seed = int(argv[2]) if len(argv) == 3 else 2
    with check.workdir("passt-check-") as d:
        os.chmod(d, 0o777)
        for start in (check.start, guest6.start) if guest6.here() else (check.start,):
            p, g = start(argv[1], d, "-m", "65520")
            try:
                cases(g, seed)
            finally:
                p.terminate()
    return 0


def cases(g, seed):
    if g.gw == guest6.GW:
        print("passt check: gap: again with IPv6")
    lost(g)
    late(g)
    both(g)
    full(g)
    r, sent, again = random.Random(seed), 0, 0
    for k in range(16):
        ok, total, n = mixed(g, 4710 + k, r, r.choice((536, 1460, 9000, MSS)))
        sent, again = sent + total, again + n
        if not ok:
            check.need(False, f"gap: random: connection {k} of seed {seed}: a byte of {total} is wrong or missing")
    check.need(True, f"gap: random: 16 connections, {sent} bytes, {again} segments sent again: each byte is right")
    us = []
    for k in range(20):
        u = slow.Upload(g, 4730 + k, MSS)
        us.append((u, open_window(u, 6 * MSS)))
    for u, base in us:
        for n in range(1, 6):
            send(u, base + n * MSS, base + (n + 1) * MSS)
    for u, base in us:
        end = time.time() + 5
        while u.acked < base + 6 * MSS and time.time() < end:
            n = (u.acked - base) // MSS
            send(u, base + n * MSS, base + (n + 1) * MSS)
            until(u, base + 6 * MSS, 0.3)
    check.need(all(right(u, base + 6 * MSS) for u, base in us), "gap: many: 20 connections with a gap at the same time: each byte is right")


if __name__ == "__main__":
    sys.exit(main(sys.argv))
