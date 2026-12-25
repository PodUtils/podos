# SPDX-License-Identifier: 0BSD
"""The guest of check.py with IPv6: the same calls, and neighbour discovery for ARP."""

import os
import socket
import struct
import subprocess
import time

import check

GUEST, GW = "fd00:99::2", "fd00:99::1"


def ip6(a):
    return socket.inet_pton(socket.AF_INET6, a)


def here():
    """Has this host IPv6 on its loopback?"""
    try:
        listen().close()
    except OSError:
        return False
    return True


def listen():
    return socket.create_server(("::1", 0), family=socket.AF_INET6)


class Guest(check.Guest):
    gw = GW

    def packet(self, proto, dst, body, at, hops=64):
        """An IPv6 packet, with the checksum at this place of the body."""
        head = ip6(GUEST) + ip6(dst)
        c = check.csum(head + struct.pack("!II", len(body), proto) + body)
        body = body[:at] + struct.pack("!H", c) + body[at + 2:]
        return struct.pack("!IHBB", 6 << 28, len(body), proto, hops) + head + body

    def arp(self):
        to = "ff02::1:ff" + ip6(GW)[13:].hex()[:2] + ":" + ip6(GW)[14:].hex()
        ask = struct.pack("!BBHI", 135, 0, 0, 0) + ip6(GW) + b"\1\1" + check.MAC
        self.s.send(b"\x33\x33" + ip6(to)[12:] + check.MAC + b"\x86\xdd" + self.packet(58, to, ask, 2, 255))
        while True:
            f = self.s.recv(65536)
            if not f:
                raise SystemExit("check: passt closed the connection")
            if f[12:14] == b"\x86\xdd" and f[20] == 58 and f[54] == 136 and f[62:78] == ip6(GW):
                self.gwmac = f[80:86]
                return

    def send(self, dst, sport, dport, flags, seq, ack=0, data=b"", wscale=None, mss=1460):
        t = check.segment(sport, dport, flags, seq, ack, data, wscale, mss)
        self.s.send(self.gwmac + check.MAC + b"\x86\xdd" + self.packet(6, dst, t, 16))

    def tcp(self, f):
        if f[12:14] != b"\x86\xdd" or f[20] != 6:
            return None
        return f[54:54 + struct.unpack("!H", f[18:20])[0]]


def start(passt, d, *args):
    path = os.path.join(d, "net6.sock")
    p = subprocess.Popen([passt, "-f", "-s", path, "--seqpacket", "--no-namespaces", "-6", "-a", GUEST, "-g", GW, "--no-dhcpv6", "--no-ra", *args],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    g = Guest(path)
    g.arp()
    return p, g


def cases(passt, d):
    """What check.py does with IPv4 for a connection, a closed port and uploads."""
    p, g = start(passt, d)
    try:
        s = listen()
        port = s.getsockname()[1]
        g.send(GW, 4001, port, check.SYN, 1000)
        fl, seq, ack, _, _ = g.recv(4001)
        c, _ = s.accept()
        g.send(GW, 4001, port, check.ACK | check.PSH, 1001, seq + 1, b"guest")
        c.settimeout(5)
        c.sendall(b"hello " + c.recv(100))
        data, end = b"", time.time() + 5
        while len(data) < 11 and time.time() < end:
            data += g.recv(4001)[3]
        check.need(fl & check.SYN and ack == 1001 and data == b"hello guest", "IPv6: tcp: data both ways")
        free = listen()
        closed = free.getsockname()[1]
        free.close()
        g.send(GW, 4002, closed, check.SYN, 5000)
        fl, _, ack, _, _ = g.recv(4002)
        check.need(fl & check.RST and ack == 5001, "IPv6: refused: a reset that acknowledges the SYN")
        check.uploads(g, listen(), 3, "IPv6: window", GW)
    finally:
        p.terminate()
