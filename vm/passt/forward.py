# SPDX-License-Identifier: 0BSD
"""A connection from the host to the guest, for check.py: the guest still has an old one
with the same ports, and answers the SYN with an ACK of that one first (T-332, patch 0017)."""

import socket
import struct

import check
from check import ACK, RST, SYN


def old_ack(g, host, hport, limit):
    """The guest still has a connection with the same ports."""
    with socket.create_connection((host, hport), timeout=5) as c:
        sp = c.getsockname()[1]
        c.sendall(b"x")
        while True:
            frame = g.s.recv(65536)
            t = g.tcp(frame)
            if t and struct.unpack("!HH", t[:4]) == (sp, 22):
                break
        if host == "::1":
            dst = socket.inet_ntop(socket.AF_INET6, frame[22:38])
        else:
            dst = socket.inet_ntoa(frame[26:30])
        isn = struct.unpack("!I", t[4:8])[0]
        check.need(t[13] == SYN, "forward: the host sends a SYN")
        ack, old = (isn + 1) & 0xffffffff, (isn + 20) & 0xffffffff
        g.send(dst, 22, sp, ACK, 9000, ack)  # right number, still no SYN
        for retry in range(8):
            g.send(dst, 22, sp, ACK, 9000, old)
            fl, seq, _, _, port = g.recv(22)
            if limit and fl == RST | ACK:
                check.need(retry > 0 and port == sp, "forward: the SYN retries end")
                try:
                    c.recv(1)
                except ConnectionResetError:
                    return
                check.need(False, "forward: the host gets a reset at the limit")
            check.need((fl, seq, port) == (RST, old, sp), "forward: an old ACK first gets its own reset")
            g.s.settimeout(0.5)
            try:
                fl, seq, _, _, port = g.recv(22)
            finally:
                g.s.settimeout(5)
            check.need((fl, seq, port) == (SYN, isn, sp), "forward: the same SYN comes again at once")
            if not limit:
                break
        else:
            check.need(False, "forward: at most seven SYN retries")
        g.send(dst, 22, sp, SYN | ACK, 1000, ack)
        check.need(g.recv(22) == (ACK, ack, 1001, b"", sp), "forward: the guest gets the handshake ACK")
        _, seq, _, data, port = g.recv(22)
        check.need((seq, data, port) == (ack, b"x", sp), "forward: the queued byte reaches the guest")
        g.send(dst, 22, sp, ACK, 1001, (ack + 1) & 0xffffffff, b"y")
        check.need(c.recv(1) == b"y", "forward: the host gets the reply")


def with_ipv6(passt, d, guest6):
    """The same with IPv6. The host has no route for it here, so passt is in local mode (0018)."""
    with guest6.listen() as free:
        hport = free.getsockname()[1]
    p, g = guest6.start(passt, d, "-t", f"::1/{hport}:22")
    try:
        for limit in (True, False):
            old_ack(g, "::1", hport, limit)
    finally:
        p.terminate()
        p.wait(5)
