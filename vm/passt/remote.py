#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The case "remote" of check.py: uploads through passt to a server that is far away.

    unshare --map-root-user --net remote.py PASST

A tun delays each packet, so the send buffer of passt gets full. passt asks the
kernel two times how full it is, with SIOCOUTQ and with SO_MEMINFO. When the queue
gets shorter between the two, passt computed a number below zero and offered the whole
window of the server (patch 0010). A seccomp notification holds each SO_MEMINFO for a
moment, so that it happens each time and not in one of some thousand.

Before that, small uploads with segments of 1460 bytes. Room for one segment became
1280 bytes by the scale of the window, less than a segment, and no update came later:
the upload stood still.
Exit codes: 0 it passes or the host has no seccomp notifications, 1 it fails, 64 usage.
"""

import ctypes
import fcntl
import heapq
import os
import platform
import socket
import struct
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check  # noqa: E402

DELAY, HOLD, MSS = 0.05, 0.0005, 61440  # seconds, seconds, the segments of an MTU of 65520
SMALL = 1460 * 200


def delay_line(seconds):
    """A tun with 10.99.0.1. A packet for 10.99.0.2 comes back to 10.99.0.1 as from
    10.99.0.3 after this time, and the answer goes the other way."""
    tun = os.open("/dev/net/tun", os.O_RDWR)
    fcntl.ioctl(tun, 0x400454CA, struct.pack("16sH", b"delay0", 0x1001))  # TUNSETIFF, IFF_TUN | IFF_NO_PI
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    for op, a in ((0x8916, "10.99.0.1"), (0x891C, "255.255.255.0")):  # SIOCSIFADDR, SIOCSIFNETMASK
        fcntl.ioctl(s, op, struct.pack("16sHH4s8x", b"delay0", socket.AF_INET, 0, socket.inet_aton(a)))
    fcntl.ioctl(s, 0x8922, struct.pack("16si20x", b"delay0", 65520))  # SIOCSIFMTU
    for name in (b"delay0", b"lo"):
        fcntl.ioctl(s, 0x8914, struct.pack("16sH22x", name, 0x41))  # SIOCSIFFLAGS, IFF_UP | IFF_RUNNING
    one, far, back = (socket.inet_aton(a) for a in ("10.99.0.1", "10.99.0.2", "10.99.0.3"))
    waiting, there = [], threading.Condition()

    def give():
        while True:
            with there:
                while not waiting or waiting[0][0] > time.monotonic():
                    there.wait(waiting[0][0] - time.monotonic() if waiting else None)
                p = heapq.heappop(waiting)[2]
            os.write(tun, p)

    def take():
        k = 0
        while True:
            p = bytearray(os.read(tun, 65535))
            if p[0] >> 4 != 4 or bytes(p[16:20]) not in (far, back):
                continue
            p[12:16], p[16:20] = (back if p[16:20] == far else far), one
            h = (p[0] & 15) * 4
            p[10:12] = p[h + 16:h + 18] = b"\0\0"
            p[10:12] = struct.pack("!H", check.csum(bytes(p[:h])))
            p[h + 16:h + 18] = struct.pack("!H", check.csum(bytes(p[12:20]) + struct.pack("!BBH", 0, 6, len(p) - h) + bytes(p[h:])))
            with there:
                k += 1
                heapq.heappush(waiting, (time.monotonic() + seconds, k, bytes(p)))
                there.notify()
    for f in (give, take):
        threading.Thread(target=f, daemon=True).start()


def hold_meminfo(pipe):
    """In the child: from now on getsockopt(SO_MEMINFO) waits for the parent, which gets
    the FD of the notifications through this socket."""
    getsockopt, seccomp = {"x86_64": (55, 317), "aarch64": (209, 277)}[platform.machine()]
    ld, jeq, ret, allow, notify = 0x20, 0x15, 0x06, 0x7FFF0000, 0x7FC00000
    rows = [(ld, 0, 0, 0), (jeq, 0, 3, getsockopt), (ld, 0, 0, 32), (jeq, 0, 1, 55),  # args[2] == SO_MEMINFO
            (ret, 0, 0, notify), (ret, 0, 0, allow)]
    code = ctypes.create_string_buffer(b"".join(struct.pack("=HBBI", *r) for r in rows))
    prog = ctypes.create_string_buffer(struct.pack("@HP", len(rows), ctypes.addressof(code)))
    libc = ctypes.CDLL(None, use_errno=True)
    libc.prctl(38, 1, 0, 0, 0)
    fd = libc.syscall(seccomp, 1, 8, prog)  # SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_NEW_LISTENER
    if fd < 0:
        pipe.send(b"n")
    else:
        socket.send_fds(pipe, [b"y"], [fd])


def let_go(fd, count):
    """In the parent: each call waits, and goes on."""
    while True:
        n = bytearray(80)
        try:
            fcntl.ioctl(fd, 0xC0502100, n)  # SECCOMP_IOCTL_NOTIF_RECV
            time.sleep(HOLD)
            fcntl.ioctl(fd, 0xC0182101, bytearray(n[:8] + struct.pack("=qiI", 0, 0, 1)))  # _SEND, _FLAG_CONTINUE
        except OSError:  # passt has ended
            return
        count.append(1)


def main(argv):
    if len(argv) != 2:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    delay_line(DELAY)
    sink = socket.create_server(("10.99.0.1", 0))
    ours, theirs = socket.socketpair()
    count = []
    with check.workdir("passt-check-") as d:
        os.chmod(d, 0o777)

        def before():
            hold_meminfo(theirs)

        def wait():
            what, fds, _, _ = socket.recv_fds(ours, 1, 1)
            if what == b"y":
                let_go(fds[0], count)
        t = threading.Thread(target=wait, daemon=True)
        t.start()
        p, g = check.start(argv[1], d, "-m", "65520", before=before)
        try:
            for k in range(5):
                threading.Thread(target=check.swallow, args=(sink,), daemon=True).start()
                took, _ = check.upload(g, sink.getsockname()[1], 4200 + k, SMALL, "10.99.0.2", 2)
                check.need(took == SMALL, f"remote: segments of 1460 bytes: passt took {took} of {SMALL} bytes")
            check.uploads(g, sink, 3, "remote", "10.99.0.2", 2, mss=MSS)
        finally:
            p.terminate()
        if not count:
            print("passt check: remote: no seccomp notifications: only the timing of the host was tested")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
