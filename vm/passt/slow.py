#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The case "slow" of check.py: a server on this host reads nothing for some time.

    slow.py PASST

The window for the guest becomes less than one segment, and mostly not zero. When the
server reads again, passt says so. The guest here never asks for it: a real one asks
after 200 ms and more (patch 0011).
And while its window is shut (patch 0014):
  again    data for the guest that got lost comes again
  cost     passt looks at such a server less than 50 times in a second
Exit codes: 0 it passes, 1 it fails, 64 usage.
"""

import os
import socket
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check  # noqa: E402
import guest6  # noqa: E402


class Upload:
    """A guest that sends whole segments only, as far as the window allows."""

    def __init__(self, g, sport, mss, isn=1000):
        self.g, self.sport, self.mss, self.isn = g, sport, mss, isn
        s = guest6.listen() if g.gw == guest6.GW else socket.create_server(("127.0.0.1", 0))
        self.port = s.getsockname()[1]
        g.s.settimeout(5)
        g.send(g.gw, sport, self.port, check.SYN, isn, wscale=8, mss=mss)
        _, self.peer, _, opts, _ = g.recv(sport, options=True)
        self.shift, self.limit = check.scale(opts), g.window
        self.server, _ = s.accept()
        self.sent, self.acked, self.window, self.data = 0, 0, g.window, 0
        self.send(b"", 0)

    def send(self, data, at):
        """These bytes, from this place in the stream on."""
        self.g.s.settimeout(5)
        self.g.send(self.g.gw, self.sport, self.port, check.ACK, (self.isn + 1 + at) % 2**32, self.peer + 1, data)

    def go(self, seconds, end=lambda: False):
        """Send, until passt has said nothing for this time or end() is true."""
        while not end():
            while self.sent + self.mss <= self.limit:
                self.send(bytes(self.mss), self.sent)
                self.sent += self.mss
            self.hear(seconds)
            if self.quiet:
                return

    def hear(self, seconds):
        self.g.s.settimeout(seconds)
        self.quiet = False
        try:
            _, _, ack, data, _ = self.g.recv(self.sport)
        except TimeoutError:
            self.quiet = True
            return
        self.data += bool(data)
        self.acked, self.window = ack - self.isn - 1 & 0xFFFFFFFF, self.g.window << self.shift
        self.limit = max(self.limit, self.acked + self.window)

    def read(self):
        """The server reads all that came."""
        self.server.setblocking(False)
        n = 0
        try:
            while b := self.server.recv(1 << 20):
                n += len(b)
        except BlockingIOError:
            return n
        return n


def wakes(pid):
    """How often this process has slept."""
    return int(check.status(pid, "voluntary_ctxt_switches"))


def main(argv):
    if len(argv) != 2:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    with check.workdir("passt-check-") as d:
        os.chmod(d, 0o777)
        for start, name in ((check.start, "slow"), (guest6.start, "IPv6: slow")) if guest6.here() else ((check.start, "slow"),):
            p, g = start(argv[1], d, "-m", "65520")
            try:
                cases(p, g, name)
            finally:
                p.terminate()
    return 0


def cases(p, g, name):
    for k, mss in enumerate((61440, 61440, 61440, 1460)):
        u = Upload(g, 4500 + k, mss)
        u.go(0.3)
        shut, took = u.window, u.read()
        u.go(1.5, lambda u=u: u.window >= u.mss)
        check.need(shut < mss <= u.window, f"{name}: segments of {mss} bytes: the window was {shut}, the server "
                   f"read {took} bytes, and now it is {u.window}")
    u = Upload(g, 4510, 1460)
    u.go(0.3)
    u.server.sendall(b"answer")
    a, t = wakes(p.pid), time.time()
    while time.time() < t + 3:
        u.hear(0.2)
    rate = (wakes(p.pid) - a) / (time.time() - t)
    check.need(u.window < 1460 and u.data > 1, f"{name}: again: the window is {u.window}, and lost data came {u.data} times in 3 s")
    check.need(rate < 50, f"{name}: cost: passt woke up {rate:.0f} times in a second")


if __name__ == "__main__":
    sys.exit(main(sys.argv))
