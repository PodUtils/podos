#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The peers of lostio.sh, each on a bess socket: flood sends small frames as fast as
the guest takes them for 40 ms, then nothing for 10 ms, so that a guest with one CPU on a
slow host still runs its programs. It ends SECONDS after the guest has come. echo sends
each frame of the type 0x88b6 back after 0 to 3 ms.

    lostio.py flood|echo SOCKET SECONDS
"""
import random
import socket
import sys
import time

FRAME = b"\xff" * 6 + b"\x02\0\0\0\0\1" + b"\x88\xb5" + b"x" * 60


def serve(kind, c, end, secs):
    c.settimeout(1)
    if kind == "flood":
        end = min(end, time.monotonic() + secs)
    while time.monotonic() < end:
        try:
            if kind == "flood":
                pause = time.monotonic() + 0.04
                while time.monotonic() < pause:
                    c.send(FRAME)
                time.sleep(0.01)
                continue
            f = c.recv(65536)
        except TimeoutError:
            continue
        if not f:
            return
        if f[12:14] == b"\x88\xb6":
            time.sleep(random.uniform(0, 0.003))
            c.send(f[6:12] + f[:6] + f[12:])


def main(kind, path, secs):
    # The guest has a minute to come, and 20 s for its last request.
    secs = float(secs)
    end = time.monotonic() + secs + 80
    with socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET) as s:
        s.bind(path)
        s.listen(4)
        s.settimeout(1)
        while time.monotonic() < end:
            try:
                c, _ = s.accept()
                with c:
                    serve(kind, c, end, secs)
                    if kind == "flood":
                        c.settimeout(None)
                        while c.recv(65536):
                            pass
            except OSError:
                pass


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in ("flood", "echo"):
        print(__doc__, file=sys.stderr)
        sys.exit(64)
    main(*sys.argv[1:])
