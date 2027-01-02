#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Check a build of passt (vm/passt/build.sh) on its host.

    check.py PASST

It starts PASST as an ordinary user would, and plays the guest on the
SOCK_SEQPACKET socket: one Ethernet frame for each message. Cases:
  arp      the gateway answers ARP
  tcp      a connection to the gateway reaches a listener of this host (no
           --fence, with the map of the gateway), and its data comes back
  refused  a closed port gives a reset that acknowledges the SYN (seq + 1)
  resend   data, a FIN, and data with a FIN, that the guest sends again because
           the ACK got lost, get an ACK again, and the host gets the data one time
  window   passt takes all that the guest sends within the window that it offers,
           and offers no more than its send buffer can have (tcp_wmem): 10 uploads
           of 48 MiB, always the whole window at once
  pause    the same to a program that stops to read one time, until the window is 0: it
           opens again by itself, and this guest never asks. And connections with no
           traffic to a program with a small window cost passt no CPU
  slow     the same without chance: the server reads nothing until the window has settled
           (slow.py)
  gap      data of the guest in another order, missing, or with the socket full (gap.py)
  edge     window right edge, FIN behind a gap, bad sequence numbers, out-of-order page
           memory, dropped ACKs, and stalls (edge.py)
  hand     old-ACK bursts, immediate-SYN RTO, and IPv6 local-mode -a (hand.py)
  IPv6     tcp, refused, window, slow, gap and edge again with IPv6 (guest6.py), where the
           host has it
  remote   the same to a server that is far away (remote.py), in a network
           namespace. Skipped where the host gives no such namespace;
           PASST_REMOTE=require makes that a failure
  forward  a port of the host (-t) reaches the guest
  fence    with --fence a SYN to a private address and to the metadata
           address gives a reset, and the listener gets no connection
  again    the same process connects again and keeps its old socket open, as a
           User-Mode Linux that restarts in place: the new connection works.
           Another process is refused while a client is there
  filter   passt has its seccomp filter and no capability. On a host that
           refuses filters and close_range() it runs with a warning, and only
           with --no-namespaces
No case needs the network of the host or root, and only "remote" a namespace.
VM_KEEP=1 keeps the work directory.
Exit codes: 0 every case passes, 1 a case fails, 64 usage.
"""

import ctypes
import os
import platform
import socket
import struct
import subprocess
import sys
import threading
import time

sys.path[:0] = [os.path.dirname(os.path.abspath(__file__)), os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")]
from workdir import workdir  # noqa: E402

GUEST, GW = "192.168.127.2", "192.168.127.1"
MAC = bytes.fromhex("5a94efe40cee")
SYN, RST, PSH, ACK, FIN = 2, 4, 8, 16, 1


def csum(b):
    if len(b) % 2:
        b += b"\0"
    s = sum(struct.unpack(f"!{len(b) // 2}H", b))
    s = (s >> 16) + (s & 0xFFFF)
    return ~(s + (s >> 16)) & 0xFFFF


class Guest:
    gw = GW

    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        self.s.settimeout(5)
        for _ in range(100):
            try:
                self.s.connect(path)
                break
            except OSError:
                time.sleep(0.05)
        else:
            raise SystemExit("check: passt gave no socket")
        self.gwmac = None

    def heard(self):
        """Does the gateway answer on this connection? A refused one is closed."""
        try:
            self.arp()
        except (OSError, SystemExit):
            return False
        return True

    def ended(self):
        """Has passt closed this connection? What it sent before comes first."""
        try:
            while self.s.recv(65536):
                pass
        except ConnectionResetError:
            return True
        except OSError:
            return False
        return True

    def arp(self):
        a = struct.pack("!HHBBH", 1, 0x800, 6, 4, 1) + MAC + socket.inet_aton(GUEST) + bytes(6) + socket.inet_aton(GW)
        self.s.send(b"\xff" * 6 + MAC + b"\x08\x06" + a)
        while True:
            f = self.s.recv(65536)
            if not f:
                raise SystemExit("check: passt closed the connection")
            if f[12:14] == b"\x08\x06" and f[20:22] == b"\0\2" and f[28:32] == socket.inet_aton(GW):
                self.gwmac = f[22:28]
                return

    def send(self, dst, sport, dport, flags, seq, ack=0, data=b"", wscale=None, mss=1460):
        t = segment(sport, dport, flags, seq, ack, data, wscale, mss)
        ph = socket.inet_aton(GUEST) + socket.inet_aton(dst) + struct.pack("!BBH", 0, 6, len(t))
        t = t[:16] + struct.pack("!H", csum(ph + t)) + t[18:]
        ip = struct.pack("!BBHHHBBH", 0x45, 0, 20 + len(t), 1, 0, 64, 6, 0) + socket.inet_aton(GUEST) + socket.inet_aton(dst)
        ip = ip[:10] + struct.pack("!H", csum(ip)) + ip[12:]
        self.s.send(self.gwmac + MAC + b"\x08\x00" + ip + t)

    def tcp(self, f):
        """The TCP segment of a frame, or None."""
        if f[12:14] != b"\x08\x00" or f[23] != 6:
            return None
        return f[14 + (f[14] & 15) * 4:14 + struct.unpack("!H", f[16:18])[0]]

    def recv(self, port, options=False):
        """The next TCP segment to a port of the guest: flags, seq, ack, data (or the
        options), source port. Its window is in self.window."""
        end = time.time() + 5
        while time.time() < end:
            t = self.tcp(self.s.recv(65536))
            if t is None:
                continue
            sp, dp, seq, ack, off, fl, window = struct.unpack("!HHIIBBH", t[:16])
            if dp == port:
                self.window, off = window, (off >> 4) * 4
                return fl, seq, ack, t[20:off] if options else t[off:], sp
        raise SystemExit(f"check: no TCP segment for port {port}")


def segment(sport, dport, flags, seq, ack, data, wscale, mss):
    """A TCP segment with no checksum."""
    opt = struct.pack("!BBH", 2, 4, mss) if flags & SYN else b""
    opt += bytes((1, 3, 3, wscale)) if wscale is not None else b""
    return struct.pack("!HHIIBBHHH", sport, dport, seq, ack, (20 + len(opt)) // 4 << 4, flags, 65535, 0, 0) + opt + data


def scale(o):
    """The scale of the window in the options of a SYN."""
    while len(o) > 2 and o[0]:
        if o[0] == 3:
            return o[2]
        o = o[1:] if o[0] == 1 else o[o[1]:]
    return 0


def upload(g, port, sport, total, dst=GW, patience=2, mss=1460):
    """Send total bytes, always as much as the window allows. The bytes that passt took
    before it asked for some again (total when it never did), and the greatest window.
    The patience, in seconds, costs time only when passt is silent: a busy host is no fault."""
    isn, data = 1000, bytes(mss)
    g.send(dst, sport, port, SYN, isn, wscale=8, mss=mss)
    _, peer, _, opts, _ = g.recv(sport, options=True)
    shift, sent, acked, most = scale(opts), 0, 0, 0
    limit, last = g.window, time.time()
    g.send(dst, sport, port, ACK, isn + 1, peer + 1)
    g.s.settimeout(patience)
    while acked < total and time.time() < last + 3 * patience:
        while sent < total and sent + len(data) <= limit:
            g.send(dst, sport, port, ACK, isn + 1 + sent, peer + 1, data)
            sent += len(data)
        try:
            _, _, ack, _, _ = g.recv(sport)
        except TimeoutError:
            if sent > acked:
                break  # data on the way and no ACK for it: it was thrown away
            continue
        n = ack - isn - 1 & 0xFFFFFFFF
        if n > acked:
            acked, last = n, time.time()
        most = max(most, g.window << shift)
        limit = max(limit, n + (g.window << shift))
    g.s.settimeout(5)
    return acked, most


def swallow(sink, pause=None, g=None):
    """Take one connection and read all of it, with one pause after so many bytes, until the window is 0."""
    c, _ = sink.accept()
    n = 0
    while b := c.recv(1 << 20):
        n += len(b)
        if pause and n > pause:
            pause = None
            end = time.time() + 5
            while g.window and time.time() < end:
                time.sleep(0.001)
            time.sleep(0.05)


def idle(g, pid, n):
    """n connections to a program with a window below one segment of an MTU of 65520."""
    s, held = socket.socket(), []
    s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 16384)
    s.bind(("127.0.0.1", 0))
    s.listen(n)
    for sport in range(4600, 4600 + n):
        g.send(GW, sport, s.getsockname()[1], SYN, 1000, wscale=8, mss=61440)
        _, seq, _, _, _ = g.recv(sport)
        g.send(GW, sport, s.getsockname()[1], ACK, 1001, seq + 1)
        held.append(s.accept())
        g.send(GW, sport, s.getsockname()[1], ACK | PSH, 1001, seq + 1, b"x" * 100)
        g.recv(sport)

    def ticks():
        with open(f"/proc/{pid}/stat", encoding="ascii") as f:
            return sum(map(int, f.read().rsplit(")", 1)[1].split()[11:13]))
    time.sleep(1)
    before = ticks()
    time.sleep(2)
    took = (ticks() - before) / os.sysconf("SC_CLK_TCK")
    need(took < 0.2, f"pause: {n} connections with no traffic and a small window: {took:.2f} s of CPU in 2 s")


def uploads(g, sink, n, what, *to, mss=1460, first=4300, pause=None, mib=48):
    """n times upload(): passt takes all, and offers no more than a send buffer can have."""
    with open("/proc/sys/net/ipv4/tcp_wmem", encoding="ascii") as f:
        room = int(f.read().split()[2])
    total = (mib << 20) // mss * mss if mss == 1460 else mss * 4000
    for k in range(n):
        threading.Thread(target=swallow, args=(sink, pause and pause + k % 10 * 300000, g), daemon=True).start()
        took, most = upload(g, sink.getsockname()[1], first + k, total, *to, mss=mss)
        need(took == total and most <= room,
             f"{what}: passt took {took >> 20} of {total >> 20} MiB and offered {most >> 10} KiB at most (send buffer: {room >> 10})")


def listener():
    s = socket.create_server(("127.0.0.1", 0))
    got = []

    def run():
        while True:
            try:
                c, _ = s.accept()
            except OSError:
                return
            got.append(1)
            c.sendall(b"hello " + c.recv(100))
            c.close()
    threading.Thread(target=run, daemon=True).start()
    return s.getsockname()[1], got


def silent():
    """A listener that takes data and sends nothing back, also no FIN. A list of
    what each connection brought."""
    s = socket.create_server(("127.0.0.1", 0))
    got, held = [], []

    def take(c, data):
        while b := c.recv(100):
            data.extend(b)

    def run():
        while True:
            c, _ = s.accept()
            held.append(c)
            got.append(bytearray())
            threading.Thread(target=take, args=(c, got[-1]), daemon=True).start()
    threading.Thread(target=run, daemon=True).start()
    return s.getsockname()[1], got


def refuse():
    """In the child: from now on the kernel refuses seccomp filters and close_range() with EPERM."""
    prctl, close_range = {"x86_64": (157, 436), "aarch64": (167, 436)}[platform.machine()]
    ld, jeq, ret, eperm, allow = 0x20, 0x15, 0x06, 0x00050001, 0x7FFF0000
    rows = [(ld, 0, 0, 0), (jeq, 4, 0, close_range), (jeq, 0, 2, prctl),
            (ld, 0, 0, 16), (jeq, 1, 0, 22),  # args[0] == PR_SET_SECCOMP
            (ret, 0, 0, allow), (ret, 0, 0, eperm)]
    code = ctypes.create_string_buffer(b"".join(struct.pack("=HBBI", *r) for r in rows))
    prog = ctypes.create_string_buffer(struct.pack("@HP", len(rows), ctypes.addressof(code)))
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.prctl(38, 1, 0, 0, 0) or libc.prctl(22, 2, prog, 0, 0):
        raise OSError(ctypes.get_errno(), "seccomp")


def status(pid, name):
    with open(f"/proc/{pid}/status", encoding="ascii") as f:
        return next(line.split()[1] for line in f if line.startswith(name + ":"))


def start(passt, d, *args, before=None):
    path = os.path.join(d, "net.sock")
    if os.path.exists(path):
        os.unlink(path)
    p = subprocess.Popen([passt, "-f", "-s", path, "--seqpacket", "--no-namespaces", "-4", "-a", GUEST, "-n", "255.255.255.0",
                          "-g", GW, "--no-dhcp", *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                         preexec_fn=before)
    g = Guest(path)
    g.arp()
    return p, g


def other_process(path):
    """Is a second process refused? It is this program with --other."""
    return subprocess.run([sys.executable, "-I", os.path.abspath(__file__), "--other", path], timeout=20).returncode == 0


def need(ok, what):
    if not ok:
        raise SystemExit(f"check: fail: {what}")
    print(f"passt check: pass: {what}")


def main(argv):
    if len(argv) == 3 and argv[1] == "--other":
        return 1 if Guest(argv[2]).heard() else 0
    if len(argv) != 2 or not os.access(argv[1], os.X_OK):
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    passt = os.path.abspath(argv[1])
    with workdir("passt-check-") as d:
        check(passt, d)
        import forward  # it needs this file, and so does guest6
        import guest6
        if guest6.here():
            forward.with_ipv6(passt, d, guest6)
            guest6.cases(passt, d)
        else:
            print("passt check: IPv6: skipped: this host has none")
    here = os.path.dirname(os.path.abspath(__file__))
    if any(subprocess.run([sys.executable, "-I", os.path.join(here, part), passt]).returncode for part in ("slow.py", "gap.py", "edge.py", "hand.py")):
        return 1
    ns = ["unshare", "--map-root-user", "--net"] if os.geteuid() else ["unshare", "--net"]
    if subprocess.run([*ns, sys.executable, "-I", "-c", "open('/dev/net/tun', 'r+b', 0)"], stderr=subprocess.DEVNULL).returncode:
        print("passt check: remote: skipped: no network namespace with a tun")
        return 1 if os.environ.get("PASST_REMOTE") == "require" else 0
    return subprocess.run([*ns, sys.executable, "-I", os.path.join(here, "remote.py"), passt]).returncode


def check(passt, d):
    if os.geteuid() == 0:  # passt drops root to nobody
        os.chmod(d, 0o777)
    p = None
    try:
        port, got = listener()
        own = str(int(status("self", "Seccomp_filters")) + 1)
        free = socket.create_server(("127.0.0.1", 0))
        closed = free.getsockname()[1]
        free.close()
        fwd = socket.create_server(("127.0.0.1", 0))
        hport = fwd.getsockname()[1]
        fwd.close()

        p, g = start(passt, d, "-t", f"127.0.0.1/{hport}:22")
        need(g.gwmac, "arp: the gateway answers")
        need(status(p.pid, "Seccomp") == "2" and status(p.pid, "Seccomp_filters") == own and int(status(p.pid, "CapEff"), 16) == 0,
             "filter: passt has its seccomp filter and no capability")
        g.send(GW, 4001, port, SYN, 1000)
        fl, seq, ack, _, _ = g.recv(4001)
        need(fl & SYN and fl & ACK and ack == 1001, "tcp: the listener of the host accepts")
        g.send(GW, 4001, port, ACK | PSH, 1001, seq + 1, b"guest")
        data = b""
        while len(data) < 11:
            data += g.recv(4001)[3]
        need(data == b"hello guest" and got, "tcp: data both ways")
        g.send(GW, 4002, closed, SYN, 5000)
        fl, _, ack, _, _ = g.recv(4002)
        need(fl & RST and ack == 5001, f"refused: a reset that acknowledges the SYN (flags {fl:#x}, ack {ack})")

        quiet, taken = silent()

        def acked(sport, want, sec=3):
            """Does an ACK with this number come within this time?"""
            g.s.settimeout(sec)
            try:
                while g.recv(sport)[2] != want:
                    pass
            except TimeoutError:
                return False
            finally:
                g.s.settimeout(5)
            return True

        def twice(sport, flags, seq, data, want, what):
            """The same segment two times: each one gets its ACK."""
            g.send(GW, sport, quiet, flags, seq, peer, data)
            need(acked(sport, want), f"resend: {what} gets an ACK")
            while acked(sport, want, 0.5):  # none is left on the way
                pass
            g.send(GW, sport, quiet, flags, seq, peer, data)
            need(acked(sport, want), f"resend: {what}, sent again, gets an ACK again")

        def brought(k, data):
            """The listener is a thread: wait for it."""
            end = time.time() + 3
            while (len(taken) <= k or len(taken[k]) < len(data)) and time.time() < end:
                time.sleep(0.01)
            return bytes(taken[k]) == data

        g.send(GW, 4004, quiet, SYN, 2000)
        peer = g.recv(4004)[1] + 1
        twice(4004, ACK | PSH, 2001, b"one ", 2005, "data")
        g.send(GW, 4004, quiet, ACK | PSH, 2001, peer, b"one two")
        need(acked(4004, 2008) and brought(0, b"one two"), "resend: old and new data in one segment: the host gets each byte one time")
        twice(4004, FIN | ACK, 2008, b"", 2009, "a FIN")
        g.send(GW, 4005, quiet, SYN, 3000)
        peer = g.recv(4005)[1] + 1
        twice(4005, FIN | ACK | PSH, 3001, b"end", 3005, "data with a FIN")
        need(brought(1, b"end"), "resend: data with a FIN: the host gets it one time")

        uploads(g, socket.create_server(("127.0.0.1", 0)), 10, "window")
        uploads(g, socket.create_server(("127.0.0.1", 0)), 30, "pause", first=4500, pause=2 << 20, mib=16)
        idle(g, p.pid, 20)

        import forward  # it needs this file
        for limit in (True, False):
            forward.old_ack(g, "127.0.0.1", hport, limit)

        path = os.path.join(d, "net.sock")
        need(other_process(path) and g.heard(), "again: another process is refused, and the client stays")
        for _ in range(3):
            old, g = g, Guest(path)  # old stays open, as in a kernel that has called exec()
            need(g.heard(), "again: the same process connects again and has the network")
            need(old.ended(), "again: passt has closed the old connection")
        need(other_process(path) and g.heard(), "again: another process is still refused")
        g.send(GW, 4003, port, SYN, 1000)
        need(g.recv(4003)[0] & SYN, "again: TCP works on the new connection")
        p.terminate()
        p.wait(5)

        p, g = start(passt, d, "--fence", "--no-map-gw")
        for dst in ("10.1.2.3", "169.254.169.254", "127.0.0.1", GW):
            before = len(got)
            g.send(dst, 4100, port, SYN, 7000)
            if dst.startswith("127."):  # no packet with this address gets an answer
                g.s.settimeout(1)
                try:
                    fl = g.recv(4100)[0]
                except TimeoutError:
                    fl = RST
                g.s.settimeout(5)
                need(not fl & SYN and len(got) == before, f"fence: {dst} is closed")
                continue
            fl, _, ack, _, _ = g.recv(4100)
            need(fl & RST and ack == 7001 and len(got) == before, f"fence: {dst} is closed")
        need(p.poll() is None, "passt still runs")
        p.terminate()
        p.wait(5)

        p, g = start(passt, d, "--fence", "--no-map-gw", before=refuse)
        g.send("10.1.2.3", 4200, port, SYN, 9000)
        fl, _, ack, _, _ = g.recv(4200)
        need(fl & RST and ack == 9001, "filter: refused by the host: passt runs, and the fence holds")
        p.terminate()
        need("without the seccomp filter" in p.communicate(timeout=5)[0], "filter: refused by the host: passt says so")
        r = subprocess.run([passt, "-f", "-s", os.path.join(d, "no.sock"), "-4", "-a", GUEST, "-n", "255.255.255.0", "-g", GW, "--no-dhcp"],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=10, preexec_fn=refuse)
        need(r.returncode and "without the seccomp filter" not in r.stdout, "filter: refused by the host: without --no-namespaces passt ends")
    finally:
        if p and p.poll() is None:
            p.terminate()


if __name__ == "__main__":
    sys.exit(main(sys.argv))
