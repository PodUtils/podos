#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""The case "edge" of check.py: window right edge, FIN behind a gap,
incomparable sequence numbers, out-of-order page memory, dropped ACKs on a full
tap socket, and stalls (patches 0019 to 0022).

    edge.py PASST [--stress]

  oow      bytes past the advertised window do not enter the stream; segments
           that cross the edge are cut at it; both handshake directions and
           unscaled windows hold, also across sequence wrap at 2^32
  fin      a FIN behind a gap or behind a full socket reaches the server as EOF
           as soon as the bytes before it go out, with no second FIN
  badseq   incomparable sequence numbers in both directions do not change the
           stream or the receive sequence
  rss      sparse writes across many 4 KiB pages in out-of-order slots return
           their memory on release, also across successive owners
  dropack  a window update dropped on a full tap socket is sent again
  gapzero  a gap while the window is zero gets repeated ACKs once the window
           opens
  stall    after a stop of more than 1 s, new out-of-order data gets repeated
           ACKs again
Exit codes: 0 it passes, 1 it fails, 64 usage.
"""

import os
import random
import signal
import socket
import struct
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check  # noqa: E402
import gap  # noqa: E402
import guest6  # noqa: E402
import slow  # noqa: E402

MSS = 61440


def recv_all(sock, timeout=1.0):
    """Read until EOF or timeout. Returns (bytes, saw_eof)."""
    sock.settimeout(timeout)
    out = bytearray()
    try:
        while True:
            b = sock.recv(65536)
            if not b:
                return bytes(out), True
            out += b
    except TimeoutError:
        return bytes(out), False


def drain_acks(g, port, shift, isn, seconds=0.3):
    """Collect (relative_ack, scaled_window) pairs for port."""
    got, end = [], time.time() + seconds
    while (left := end - time.time()) > 0:
        g.s.settimeout(left)
        try:
            _, _, ack, _, _ = g.recv(port)
        except TimeoutError:
            break
        got.append(((ack - isn - 1) & 0xFFFFFFFF, g.window << shift))
    g.s.settimeout(5)
    return got


def rss_kib(pid):
    with open(f"/proc/{pid}/status", encoding="ascii") as f:
        for line in f:
            if line.startswith("VmRSS:"):
                return int(line.split()[1])
    return 0


def test_oow_guest(g, sport, isn, wscale, tag):
    """Out-of-window and straddling segments on a guest-initiated connection."""
    s = guest6.listen() if g.gw == guest6.GW else socket.create_server(("127.0.0.1", 0))
    port = s.getsockname()[1]
    g.send(g.gw, sport, port, check.SYN, isn, wscale=wscale, mss=1460)
    _, peer, _, opts, _ = g.recv(sport, options=True)
    shift = check.scale(opts)
    if wscale is None:
        check.need(shift == 0, f"{tag}: unscaled SYN gets no window scale option")
    elif wscale > 14:
        check.need(shift > 0, f"{tag}: WS={wscale} keeps scaling negotiated (shift={shift})")
    edge = g.window  # SYN-ACK window is unscaled (RFC 7323)
    srv, _ = s.accept()
    g.send(g.gw, sport, port, check.ACK, (isn + 1) & 0xFFFFFFFF, (peer + 1) & 0xFFFFFFFF)
    # Payload-free ACK must not advance seq_max_from_tap or trigger dup-ACKs.
    g.send(g.gw, sport, port, check.ACK, (isn + 1 + edge + 500) & 0xFFFFFFFF, (peer + 1) & 0xFFFFFFFF)
    # Segment fully beyond edge must be dropped, even inside the 4 MiB OOO ring.
    g.send(g.gw, sport, port, check.ACK, (isn + 1 + edge + 4096) & 0xFFFFFFFF, (peer + 1) & 0xFFFFFFFF, b"STALE_OOW!")
    drain_acks(g, sport, shift, isn, 0.15)
    # Segment straddling edge: keep only bytes before edge, clip the tail.
    head_len = 64
    tail_len = 64
    straddle = b"K" * head_len + b"X" * tail_len
    g.send(g.gw, sport, port, check.ACK, (isn + 1 + edge - head_len) & 0xFFFFFFFF, (peer + 1) & 0xFFFFFFFF, straddle)
    # Fill [0, edge - head_len) cleanly.
    pos = 0
    while pos < edge - head_len:
        chunk = min(1460, edge - head_len - pos)
        g.send(g.gw, sport, port, check.ACK, (isn + 1 + pos) & 0xFFFFFFFF, (peer + 1) & 0xFFFFFFFF, b"A" * chunk)
        pos += chunk
    drain_acks(g, sport, shift, isn, 0.2)
    got, _ = recv_all(srv, 0.4)
    want = b"A" * (edge - head_len) + b"K" * head_len
    check.need(got == want and b"X" not in got and b"STALE_OOW!" not in got,
               f"{tag}: window edge kept {len(got)} of {len(want)} bytes and dropped out-of-window data")
    # Send FIN after the clipped edge to close cleanly.
    g.send(g.gw, sport, port, check.RST, (isn + 1 + edge) & 0xFFFFFFFF, (peer + 1) & 0xFFFFFFFF)
    srv.close()
    s.close()


def test_oow_host(passt, d, v6):
    """Unscaled SYN window and right edge on a host-initiated connection (-t)."""
    host = "::1" if v6 else "127.0.0.1"
    with (guest6.listen() if v6 else socket.create_server((host, 0))) as free:
        hport = free.getsockname()[1]
    starter = guest6.start if v6 else check.start
    p, g = starter(passt, d, "-t", f"{host}/{hport}:2200")
    try:
        for wscale, label in ((8, "scaled"), (15, "ws15"), (None, "unscaled")):
            with socket.create_connection((host, hport), timeout=5) as c:
                sp = c.getsockname()[1]
                while True:
                    f = g.s.recv(65536)
                    t = g.tcp(f)
                    if t and struct.unpack("!HH", t[:4]) == (sp, 2200):
                        break
                dst = socket.inet_ntop(socket.AF_INET6, f[22:38]) if v6 else socket.inet_ntoa(f[26:30])
                peer_isn, _, off_b, fl, syn_wnd = struct.unpack("!IIBBH", t[4:16])
                syn_opts = t[20:(off_b >> 4) * 4]
                host_ws = check.scale(syn_opts) if wscale is not None else 0
                check.need(fl & check.SYN and syn_wnd > 0, f"edge: host-{label}: host SYN carries unscaled window {syn_wnd}")
                isn = 0xFFFFFF00  # wrap across 2^32
                g.send(dst, 2200, sp, check.SYN | check.ACK, isn, (peer_isn + 1) & 0xFFFFFFFF, wscale=wscale, mss=1460)
                fl2, _, ack2, _, _ = g.recv(2200)
                check.need(fl2 & check.ACK and ack2 == ((isn + 1) & 0xFFFFFFFF), f"edge: host-{label}: handshake ACK")
                edge = max(syn_wnd, g.window << host_ws)
                # Send out-of-window data and a straddling segment across edge, then close the gap.
                head_len = 64
                if edge <= (2 << 20):
                    g.send(dst, 2200, sp, check.ACK, (isn + 1 + edge + 4096) & 0xFFFFFFFF, (peer_isn + 1) & 0xFFFFFFFF, b"BADHOST!")
                    g.send(dst, 2200, sp, check.ACK, (isn + 1 + edge - head_len) & 0xFFFFFFFF, (peer_isn + 1) & 0xFFFFFFFF, b"K" * head_len + b"X" * 64)
                    pos = 0
                    while pos < edge - head_len:
                        chunk = min(1460, edge - head_len - pos)
                        g.send(dst, 2200, sp, check.ACK, (isn + 1 + pos) & 0xFFFFFFFF, (peer_isn + 1) & 0xFFFFFFFF, b"A" * chunk)
                        pos += chunk
                    got, _ = recv_all(c, 0.4)
                    want = b"A" * (edge - head_len) + b"K" * head_len
                    check.need(got == want and b"X" not in got and b"BADHOST!" not in got,
                               f"edge: host-{label}: kept {len(got)}/{len(want)} bytes, dropped out-of-window data")
                g.send(dst, 2200, sp, check.RST, (isn + 1 + edge) & 0xFFFFFFFF, (peer_isn + 1) & 0xFFFFFFFF)
    finally:
        p.terminate()
        p.wait(5)


def test_fin_gap(g, sport, isn, tag):
    """FIN behind a gap and FIN behind a full socket (EPOLLOUT)."""
    # Case 1: FIN behind a missing segment (also tests 2^32 sequence wrap).
    u = slow.Upload(g, sport, 1460, isn=isn)
    g.send(g.gw, sport, u.port, check.ACK | check.FIN, (isn + 1 + 200) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, b"TAIL")
    drain_acks(g, sport, u.shift, isn, 0.15)
    # Extra data after FIN must be ignored.
    g.send(g.gw, sport, u.port, check.ACK, (isn + 1 + 204) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, b"NOPE")
    # Fill the missing 200 bytes.
    g.send(g.gw, sport, u.port, check.ACK, (isn + 1) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, b"H" * 200)
    acks = drain_acks(g, sport, u.shift, isn, 0.3)
    got, eof = recv_all(u.server, 1.0)
    check.need(got == b"H" * 200 + b"TAIL" and eof and any(a[0] == 205 for a in acks),
               f"{tag}: FIN behind gap: {len(got)} bytes, eof={eof}, acks={[a[0] for a in acks]}")
    u.server.close()

    # Case 2: FIN at the exact advertised right edge behind a gap is accepted;
    # a FIN strictly beyond the advertised right edge is rejected.
    u2 = slow.Upload(g, sport + 1, 1460, isn=isn)
    edge = u2.window
    # Reject a FIN strictly past the right edge.
    g.send(g.gw, sport + 1, u2.port, check.ACK | check.FIN, (isn + 1 + edge + 1) & 0xFFFFFFFF, (u2.peer + 1) & 0xFFFFFFFF, b"")
    drain_acks(g, sport + 1, u2.shift, isn, 0.1)
    # Accept a FIN right at the advertised right edge behind a gap.
    tail = b"END!"
    g.send(g.gw, sport + 1, u2.port, check.ACK | check.FIN, (isn + 1 + edge - len(tail)) & 0xFFFFFFFF, (u2.peer + 1) & 0xFFFFFFFF, tail)
    drain_acks(g, sport + 1, u2.shift, isn, 0.1)
    pos = 0
    while pos < edge - len(tail):
        chunk = min(1460, edge - len(tail) - pos)
        g.send(g.gw, sport + 1, u2.port, check.ACK, (isn + 1 + pos) & 0xFFFFFFFF, (u2.peer + 1) & 0xFFFFFFFF, b"B" * chunk)
        pos += chunk
    acks2 = drain_acks(g, sport + 1, u2.shift, isn, 0.4)
    got2, eof2 = recv_all(u2.server, 1.5)
    check.need(got2 == b"B" * (edge - len(tail)) + tail and eof2 and any(a[0] == edge + 1 for a in acks2),
               f"{tag}: FIN at exact window edge: {len(got2)}/{edge} bytes, eof={eof2}")
    u2.server.close()


def test_bad_seq(g, sport, tag):
    """Incomparable sequence numbers in both directions do not corrupt the stream."""
    isn = 40000
    u = slow.Upload(g, sport, 1460, isn=isn)
    for bad in ((1 << 24) + 100, 0x80000000, -(1 << 24) - 100):
        g.send(g.gw, sport, u.port, check.ACK, (isn + 1) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, b"OK")
        g.send(g.gw, sport, u.port, check.ACK, (isn + 1 + bad) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, b"BADSEQ")
        acks = drain_acks(g, sport, u.shift, isn, 0.15)
        check.need(len(acks) > 0 and all(a[0] == 2 for a in acks), f"{tag}: badseq offset {bad:#x}: acks={acks}")
    got, _ = recv_all(u.server, 0.3)
    check.need(got == b"OK", f"{tag}: incomparable sequence numbers left stream intact ({got!r})")
    g.send(g.gw, sport, u.port, check.RST, (isn + 3) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF)
    u.server.close()

    # Keepalive in a multi-packet batch must still apply its piggybacked ACK.
    s2 = guest6.listen() if g.gw == guest6.GW else socket.create_server(("127.0.0.1", 0))
    p2 = s2.getsockname()[1]
    g.send(g.gw, sport + 1, p2, check.SYN, 50000, wscale=None, mss=1460)
    _, pseq, _, _, _ = g.recv(sport + 1)
    srv2, _ = s2.accept()
    g.send(g.gw, sport + 1, p2, check.ACK, 50001, (pseq + 1) & 0xFFFFFFFF)
    want_down = b"D" * 70000
    threading.Thread(target=srv2.sendall, args=(want_down,), daemon=True).start()
    got_down = b""
    g.s.settimeout(0.4)
    while len(got_down) < 65535:
        try:
            _, _, _, chunk, _ = g.recv(sport + 1)
            got_down += chunk
        except TimeoutError:
            break
    # Send guest data (stale ACK) followed by keepalive (advancing ACK) in one burst.
    g.send(g.gw, sport + 1, p2, check.ACK, 50001, (pseq + 1) & 0xFFFFFFFF, b"UP")
    g.send(g.gw, sport + 1, p2, check.ACK, 50000, (pseq + 1 + len(got_down)) & 0xFFFFFFFF)
    end = time.time() + 1.5
    while len(got_down) < len(want_down) and time.time() < end:
        try:
            _, _, _, chunk, _ = g.recv(sport + 1)
            got_down += chunk
        except TimeoutError:
            break
    g.s.settimeout(5)
    up_got, _ = recv_all(srv2, 0.3)
    check.need(up_got == b"UP" and len(got_down) == len(want_down),
               f"{tag}: keepalive in batch kept data ({up_got!r}) and advanced ACK ({len(got_down)}/{len(want_down)})")
    g.send(g.gw, sport + 1, p2, check.RST, 50003, (pseq + 1 + len(got_down)) & 0xFFFFFFFF)
    srv2.close()
    s2.close()


def test_ooo_rss(p, g):
    """Sparse writes across 4 KiB pages return memory on release, also across owners."""
    # Warm up passt static tap buffers once before taking the RSS baseline.
    warm = slow.Upload(g, 5399, MSS, isn=1000)
    for _ in range(64):
        warm.send(b"W", 0)
    drain_acks(g, 5399, warm.shift, 1000, 0.15)
    g.send(g.gw, 5399, warm.port, check.RST, 1001, (warm.peer + 1) & 0xFFFFFFFF)
    warm.server.close()
    time.sleep(0.1)
    rss0 = rss_kib(p.pid)

    # 16 waves x 16 concurrent connections: each wave shifts ISN by 64 KiB and
    # writes 15 1-byte segments spaced 4 KiB apart inside the initial window.
    # Each slot sees 240 distinct 4 KiB pages (15 MiB total) from only 240 bytes.
    # Unpatched passt keeps all 15 MiB; page counting releases slots above 64 pages.
    rss_max = rss0
    for w in range(16):
        isn = (w + 1) * 65536
        conns = []
        for k in range(16):
            u = slow.Upload(g, 6000 + w * 16 + k, MSS, isn=isn)
            for pg in range(1, 16):
                u.send(b"Z", pg * 4096)
            conns.append(u)
        time.sleep(0.05)
        rss_max = max(rss_max, rss_kib(p.pid))
        for u in conns:
            g.send(g.gw, u.sport, u.port, check.RST, (isn + 1) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF)
            u.server.close()
        time.sleep(0.02)
    time.sleep(0.15)
    rss_after = rss_kib(p.pid)
    check.need(rss_max - rss0 < 7168 and rss_after - rss0 < 5120,
               f"edge: rss: 16 waves x 16 sparse slots stayed bounded (before={rss0} peak={rss_max} after={rss_after} KiB)")

    # Single-owner release: 16 concurrent connections each touching 15 pages inside
    # the initial window across 5 waves (75 > 64 pages/slot) triggers MADV_DONTNEED
    # and drops RSS back near baseline on RST.
    rss_drop = 0
    for w in range(5):
        isn = (w + 20) * 65536
        conns2 = []
        for k in range(16):
            u = slow.Upload(g, 6300 + w * 16 + k, 1460, isn=isn)
            for pg in range(1, 16):
                u.send(b"Q", pg * 4096)
            conns2.append(u)
        time.sleep(0.05)
        pk = rss_kib(p.pid)
        for u in conns2:
            g.send(g.gw, u.sport, u.port, check.RST, (isn + 1) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF)
            u.server.close()
        time.sleep(0.1)
        rss_drop = max(rss_drop, pk - rss_kib(p.pid))
    check.need(rss_drop > 2048,
               f"edge: rss: 16 sparse slots released {rss_drop} KiB via MADV_DONTNEED on crossing 64 pages")


def test_drop_ack(g):
    """A window update dropped on a full tap socket is retried once the socket drains."""
    u = slow.Upload(g, 5600, MSS, isn=1000)
    u.go(0.3)
    check.need(u.window == 0, f"edge: dropack: filled to zero window ({u.window})")
    # Open all 12 Host->Guest connections before blasting so no SYN-ACK drops on a full tap socket.
    dls = []
    for i in range(12):
        srv = socket.create_server(("127.0.0.1", 0))
        sp = 5610 + i
        mss = 536 if i >= 8 else MSS
        g.send(g.gw, sp, srv.getsockname()[1], check.SYN, 1000, wscale=8, mss=mss)
        _, peer, _, _, _ = g.recv(sp)
        c, _ = srv.accept()
        g.send(g.gw, sp, srv.getsockname()[1], check.ACK, 1001, (peer + 1) & 0xFFFFFFFF)
        dls.append((c, srv))
    for c, _ in dls:
        def blast(sock=c):
            try:
                sock.sendall(b"X" * (8 << 20))
            except OSError:
                pass
        threading.Thread(target=blast, daemon=True).start()
    time.sleep(0.35)
    drained = u.read()
    time.sleep(0.45)  # timer fires while tap socket is full
    for c, srv in dls:
        try:
            c.close()
            srv.close()
        except OSError:
            pass
    # Drain queued frames and check that an open window update for port 5600 arrives!
    opened = 0
    end = time.time() + 2.5
    g.s.settimeout(0.3)
    while time.time() < end:
        try:
            f = g.s.recv(65536)
        except TimeoutError:
            if opened >= MSS:
                break
            continue
        t = g.tcp(f)
        if not t:
            continue
        _, dp, _, ack, _, _, wnd = struct.unpack("!HHIIBBH", t[:16])
        if dp == 5600:
            opened = max(opened, wnd << u.shift)
            if opened >= MSS:
                break
    g.s.settimeout(5)
    check.need(drained > 0 and opened >= MSS,
               f"edge: dropack: recovered open window {opened} after full tap socket (drained {drained})")
    u.server.close()


def test_gap_zero_and_stall(p, g, tag):
    """Gap during zero window gets dup-ACKs on open; SIGSTOP stall re-asks after >= 1 s."""
    # Gap during zero window
    u = slow.Upload(g, 5700, MSS, isn=5000)
    u.go(0.3)
    check.need(u.window < MSS and u.limit - u.acked >= 2,
               f"{tag}: gapzero: window shut ({u.window}) with room {u.limit - u.acked} inside wnd_end")
    u.send(b"G", u.acked + 1)
    before = drain_acks(g, 5700, u.shift, 5000, 0.2)
    u.read()
    after = drain_acks(g, 5700, u.shift, 5000, 0.8)
    open_acks = [a for a in after if a[1] >= MSS]
    check.need(len(before) <= 2 and gap.repeated(open_acks) >= 3,
               f"{tag}: gapzero: {len(before)} zero-wnd ACKs, then {gap.repeated(open_acks)} repeated open-wnd ACKs")
    u.server.close()

    # SIGSTOP stall > 1 s: re-asks when new out-of-order data arrives after SIGCONT
    seg = 1460
    u2 = slow.Upload(g, 5701, seg, isn=7000)
    gap.send(u2, seg, 2 * seg)
    first = [a for a in drain_acks(g, 5701, u2.shift, 7000, 0.3) if a[0] == 0]
    check.need(gap.repeated(first) >= 3, f"{tag}: stall: initial gap got {gap.repeated(first)} repeated ACKs")
    os.kill(p.pid, signal.SIGSTOP)
    try:
        time.sleep(1.2)
    finally:
        os.kill(p.pid, signal.SIGCONT)
    gap.send(u2, 2 * seg, 3 * seg)
    second = [a for a in drain_acks(g, 5701, u2.shift, 7000, 0.4) if a[0] == 0]
    check.need(gap.repeated(second) >= 3, f"{tag}: stall: after SIGSTOP, OOO segment got {gap.repeated(second)} fresh repeated ACKs")
    gap.send(u2, 0, seg)
    check.need(gap.drain_until(u2, 3 * seg),
               f"{tag}: stall: missing segment closed the gap after SIGSTOP")
    u2.server.close()


def stress(passt):
    """Chaos stress: 1,000+ connections across SIGSTOP stalls, gaps, FINs, and window edges."""
    with check.workdir("passt-stress-") as d:
        os.chmod(d, 0o777)
        p, g = check.start(passt, d, "-m", "65520")
        try:
            r = random.Random(20261229)
            ok = 0
            total = 1024
            stalls = 0
            for k in range(total):
                sport = 10000 + (k % 20000)
                isn = r.choice((1000, 0xFFFFF800, r.randrange(1 << 32)))
                mss = r.choice((536, 1460, 9000))
                u = slow.Upload(g, sport, mss, isn=isn)
                # Build 4 to 8 segments inside window, shuffle, drop first, attach FIN to last
                nseg = r.randrange(4, 9)
                seg_len = min(mss, max(64, (u.window - 256) // nseg))
                chunks = [r.randbytes(seg_len) for _ in range(nseg)]
                payload = b"".join(chunks)
                order = list(range(1, nseg))
                r.shuffle(order)
                for idx in order:
                    fl = check.ACK | (check.FIN if idx == nseg - 1 else 0)
                    g.send(g.gw, sport, u.port, fl, (isn + 1 + idx * seg_len) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, chunks[idx])
                # Also inject an out-of-window garbage packet and an incomparable seq packet
                g.send(g.gw, sport, u.port, check.ACK, (isn + 1 + u.window + 8192) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, b"OOW!")
                g.send(g.gw, sport, u.port, check.ACK, (isn + 1 + 0x80000000) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, b"BAD!")
                if k % 64 == 0:
                    os.kill(p.pid, signal.SIGSTOP)
                    try:
                        time.sleep(0.05)
                    finally:
                        os.kill(p.pid, signal.SIGCONT)
                    stalls += 1
                # Close the gap with segment 0
                g.send(g.gw, sport, u.port, check.ACK, (isn + 1) & 0xFFFFFFFF, (u.peer + 1) & 0xFFFFFFFF, chunks[0])
                got, eof = recv_all(u.server, 3.0)
                check.need(got == payload and eof,
                           f"stress: conn {k + 1}/{total}: got {len(got)}/{len(payload)} bytes, eof={eof}") if (got != payload or not eof) else None
                u.server.close()
                drain_acks(g, sport, u.shift, isn, 0.002)
                ok += 1
            check.need(ok == total, f"stress: {ok}/{total} stalled chaos connections passed ({stalls} SIGSTOP cycles, 0 hangs, 0 corrupt)")
        finally:
            p.terminate()
            p.wait(5)


def main(argv):
    if len(argv) not in (2, 3) or (len(argv) == 3 and argv[2] != "--stress"):
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    passt = argv[1]
    if len(argv) == 3:
        stress(passt)
        return 0
    with check.workdir("passt-edge-") as d:
        os.chmod(d, 0o777)
        for starter, v6, tag in ((check.start, False, "edge"), (guest6.start, True, "IPv6: edge")) if guest6.here() else ((check.start, False, "edge"),):
            test_oow_host(passt, d, v6)
            p, g = starter(passt, d, "-m", "65520")
            try:
                test_oow_guest(g, 5300, 1000, 8, f"{tag}: scaled")
                test_oow_guest(g, 5301, 0xFFFFF000, 8, f"{tag}: wrap")
                test_oow_guest(g, 5302, 2000, None, f"{tag}: unscaled")
                test_oow_guest(g, 5303, 2500, 15, f"{tag}: ws15")
                test_fin_gap(g, 5310, 3000, f"{tag}: normal")
                test_fin_gap(g, 5312, 0xFFFFFF80, f"{tag}: wrap")
                test_bad_seq(g, 5320, tag)
                if not v6:
                    test_ooo_rss(p, g)
                    test_drop_ack(g)
                test_gap_zero_and_stall(p, g, tag)
            finally:
                p.terminate()
                p.wait(5)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
