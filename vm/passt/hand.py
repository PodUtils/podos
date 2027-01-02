#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The case "hand" of check.py: old-ACK bursts, immediate-SYN RTO, and IPv6
local-mode forwarding with link-local -a or no -g (patch 0023, T-342).

    hand.py PASST

  batch    ten old ACKs in one burst reset the old guest state and spend at
           most one SYN try, so the new host connection still completes
  rto      an immediate SYN after an old ACK keeps the 1 s initial RTO rather
           than the 3 s timer-retry RTO
  ll6      with -a fe80::... or without -g in local mode, a host connection
           from ::1 reaches the configured guest address instead of ::
Exit codes: 0 it passes, 1 it fails, 64 usage.
"""

import os
import signal
import socket
import struct
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check  # noqa: E402
import guest6  # noqa: E402


def free_port(v6=False):
    with (guest6.listen() if v6 else socket.create_server(("127.0.0.1", 0))) as s:
        return s.getsockname()[1]


def test_batch_and_rto(passt, d):
    """Ten old ACKs in one burst keep the new connection alive with a 1 s RTO."""
    hport = free_port(False)
    p, g = check.start(passt, d, "-t", f"127.0.0.1/{hport}:2210")
    try:
        with socket.create_connection(("127.0.0.1", hport), timeout=5) as c:
            sp = c.getsockname()[1]
            fl, seq, _, _, _ = g.recv(2210)
            check.need(fl & check.SYN, "hand: batch: host sends SYN")

            # Stop passt briefly so all 10 old ACKs land in a single recvmmsg() batch.
            os.kill(p.pid, signal.SIGSTOP)
            try:
                for k in range(10):
                    g.send(g.gw, 2210, sp, check.ACK, 7000 + k, (seq + 5000 + k) & 0xFFFFFFFF)
            finally:
                os.kill(p.pid, signal.SIGCONT)

            # Collect all RSTs and SYNs that arrive within 0.35 s.
            rsts = syns = 0
            g.s.settimeout(0.35)
            end = time.time() + 0.35
            while time.time() < end:
                try:
                    fl2, seq2, _, _, _ = g.recv(2210)
                except TimeoutError:
                    break
                if fl2 & check.RST:
                    rsts += 1
                elif fl2 & check.SYN and seq2 == seq:
                    syns += 1
            g.s.settimeout(5)
            check.need(rsts == 10 and syns == 1,
                       f"hand: batch: 10 old ACKs in one batch got {rsts} RSTs and {syns} SYN (not reset)")

            # Complete the handshake and measure first retransmit RTO (must be ~1 s, not 3 s).
            g.send(g.gw, 2210, sp, check.SYN | check.ACK, 9000, (seq + 1) & 0xFFFFFFFF, mss=1460)
            fl3, _, ack3, _, _ = g.recv(2210)
            check.need(fl3 & check.ACK and ack3 == 9001, "hand: batch: connection completes after old-ACK burst")

            c.sendall(b"RTO!")
            fl4, dseq, _, d1, _ = g.recv(2210)
            check.need(d1 == b"RTO!", "hand: rto: first data segment arrives")
            t0 = time.monotonic()
            g.s.settimeout(2.2)
            try:
                _, dseq2, _, d2, _ = g.recv(2210)
                dt = time.monotonic() - t0
            except TimeoutError:
                dt = time.monotonic() - t0
                dseq2, d2 = None, b""
            g.s.settimeout(5)
            check.need(d2 == b"RTO!" and dseq2 == dseq and dt < 2.0,
                       f"hand: rto: first retransmit arrived in {dt:.2f} s (< 2.0 s, not 3 s)")
            g.send(g.gw, 2210, sp, check.RST, 9001, (dseq + len(d1)) & 0xFFFFFFFF)
    finally:
        p.terminate()
        p.wait(5)


def test_ll6(passt, d):
    """Link-local -a and global -a without -g forward ::1 connections to -a, not ::."""
    if not guest6.here():
        print("passt check: hand: ll6: skipped: no IPv6")
        return
    cases = [
        ("linklocal-a", ["-a", "fe80::2"], "fe80::2"),
        ("no-gw-ula-a", ["-a", "fd00:1234::2"], "fd00:1234::2"),
    ]
    for label, extra, want_dst in cases:
        hport = free_port(True)
        sock = os.path.join(d, f"ll6-{label}.sock")
        if os.path.exists(sock):
            os.unlink(sock)
        cmd = [passt, "-f", "-s", sock, "--seqpacket", "--no-namespaces",
               "-6", *extra, "--no-dhcpv6", "--no-ra",
               "-t", f"::1/{hport}:2220"]
        p = check.subprocess.Popen(cmd, stdout=check.subprocess.DEVNULL,
                                   stderr=check.subprocess.DEVNULL)
        try:
            g = guest6.Guest(sock)
            c = None
            for _ in range(60):
                try:
                    c = socket.create_connection(("::1", hport), timeout=5)
                    break
                except ConnectionRefusedError:
                    time.sleep(0.05)
            check.need(c is not None, f"hand: ll6 ({label}): host listener ready")
            with c:
                sp = c.getsockname()[1]
                g.s.settimeout(3)
                dst = None
                end = time.time() + 3
                while time.time() < end:
                    f = g.s.recv(65536)
                    t = g.tcp(f)
                    if t and struct.unpack("!HH", t[:4]) == (sp, 2220):
                        dst = socket.inet_ntop(socket.AF_INET6, f[38:54])
                        break
                check.need(dst == want_dst,
                           f"hand: ll6 ({label}): host ::1 SYN went to {dst} (want {want_dst})")
        finally:
            p.terminate()
            p.wait(5)


def main(argv):
    if len(argv) != 2:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    with check.workdir("passt-hand-") as d:
        os.chmod(d, 0o777)
        test_batch_and_rto(argv[1], d)
        test_ll6(argv[1], d)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
