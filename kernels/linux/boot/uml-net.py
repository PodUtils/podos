#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
# The host end of the network check of a UML guest (check.sh, net.c).
#
#   uml-net.py bess SOCKET ADDR SECONDS   a bess peer on SOCKET
#   uml-net.py tap IFNAME ADDR/N          a persistent tap with ADDR/N, up
#
# bess: listen on the Unix SOCK_SEQPACKET socket SOCKET (one Ethernet
# frame per message, the bess transport of the vector driver), answer
# ARP requests and ICMP echo requests for ADDR, and stop after SECONDS. A
# guest that closes the socket (its interface goes down) can connect again.
# An echo request with the id 0x5442 gets 400 replies (vecnet.c). One with the id
# 0x5443 gets none: the peer goes, and comes back as vecpeer.c says. One with the
# id 0x5444 gets 400 echo requests: the guest must answer them.
# It is a minimal peer for a check, not a network stack: for a real
# network give the guest slirp4netns --target-type=bess (kernels/README.md).
# tap: make the tap IFNAME in the current network namespace (root or
# CAP_NET_ADMIN there), give it ADDR/N and set it up; the kernel of the
# host answers the echo requests.
# Exit codes: 0 done, 1 an error (one line on stderr), 64 usage.
import fcntl
import ipaddress
import os
import socket
import struct
import sys
import time

MAC = bytes.fromhex("020000005301")


def csum(b):
    if len(b) % 2:
        b += b"\0"
    s = sum(struct.unpack("!%dH" % (len(b) // 2), b))
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return ~s & 0xFFFF


def answer(f, ip):
    """The reply frame to the frame f, or None."""
    if len(f) < 42 or f[12:14] not in (b"\x08\x06", b"\x08\x00"):
        return None
    if f[12:14] == b"\x08\x06":
        # ARP request (op 1) for ip: reply (op 2) with MAC.
        if f[20:22] != b"\0\1" or f[38:42] != ip:
            return None
        arp = f[14:20] + b"\0\2" + MAC + ip + f[22:28] + f[28:32]
        return f[6:12] + MAC + b"\x08\x06" + arp
    ihl = (f[14] & 15) * 4
    if f[23] != 1 or f[30:34] != ip or len(f) < 14 + ihl + 8 or f[14 + ihl] != 8:
        return None
    total = struct.unpack("!H", f[16:18])[0]
    icmp = bytearray(f[14 + ihl : 14 + total])
    icmp[0], icmp[2:4] = 0, b"\0\0"
    icmp[2:4] = struct.pack("!H", csum(bytes(icmp)))
    hdr = bytearray(f[14 : 14 + ihl])
    hdr[8], hdr[10:12], hdr[12:16], hdr[16:20] = 64, b"\0\0", f[30:34], f[26:30]
    hdr[10:12] = struct.pack("!H", csum(bytes(hdr)))
    return f[6:12] + MAC + b"\x08\x00" + bytes(hdr) + bytes(icmp)


def burst(r):
    """The frame to send 400 times when r is an echo reply with the id 0x5442 (r)
    or 0x5444 (an echo request made of r), or None."""
    icmp = 14 + (r[14] & 15) * 4
    if r[12:14] != b"\x08\x00" or r[icmp + 4 : icmp + 6] not in (b"\x54\x42", b"\x54\x44"):
        return None
    if r[icmp + 5] == 0x42:
        return r
    q = bytearray(r)
    q[icmp], q[icmp + 2 : icmp + 4] = 8, b"\0\0"
    q[icmp + 2 : icmp + 4] = struct.pack("!H", csum(bytes(q[icmp:])))
    return bytes(q)


def listen(path):
    if os.path.lexists(path):
        os.unlink(path)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
    srv.bind(path)
    srv.listen(1)
    return srv


def go(f):
    """The kind and the seconds, if f tells the peer to go (vecpeer.c)."""
    icmp = 14 + (f[14] & 15) * 4 if len(f) > 14 else 0
    if f[12:14] == b"\x08\x00" and f[23] == 1 and f[icmp : icmp + 1] == b"\x08" and f[icmp + 4 : icmp + 6] == b"\x54\x43":
        return f[icmp + 6], f[icmp + 7]
    return None


def away(path, srv, conn, kind, seconds):
    """The peer goes; the socket that listens, and the connection if it stays."""
    if kind in (4, 5):
        time.sleep(seconds)
        return srv, conn
    if kind == 2:
        time.sleep(1)
    conn.close()
    if kind == 1:
        return srv, None
    srv.close()
    if kind != 3:
        time.sleep(seconds)
        return listen(path), None
    srv = listen(path)
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        srv.settimeout(max(0.01, end - time.monotonic()))
        try:
            srv.accept()[0].close()
        except socket.timeout:
            break
    return srv, None


def bess(path, addr, seconds):
    ip = socket.inet_aton(addr)
    end = time.monotonic() + seconds
    srv = listen(path)
    conn = None
    replies = 0
    while time.monotonic() < end:
        left = max(0.1, end - time.monotonic())
        try:
            if conn is None:
                srv.settimeout(left)
                conn, _ = srv.accept()
            conn.settimeout(left)
            f = conn.recv(65536)
            if not f:
                raise ConnectionResetError
            if go(f):
                srv, conn = away(path, srv, conn, *go(f))
                continue
            r = answer(f, ip)
            many = burst(r) if r else None
            for _ in range(0 if not r else 400 if many else 1):
                conn.send(many or r)
                replies += 1
        except socket.timeout:
            break
        except (ConnectionResetError, BrokenPipeError):
            conn.close()
            conn = None
    print("uml-net: bess: %d replies" % replies, file=sys.stderr)


def tap(ifname, cidr):
    net = ipaddress.ip_interface(cidr)
    tun = os.open("/dev/net/tun", os.O_RDWR)
    # TUNSETIFF with IFF_TAP | IFF_NO_PI, then TUNSETPERSIST: the vector
    # driver of the guest opens the tap by name.
    fcntl.ioctl(tun, 0x400454CA, struct.pack("16sH", ifname.encode(), 0x0002 | 0x1000))
    fcntl.ioctl(tun, 0x400454CB, 1)
    os.close(tun)
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

    def ifreq(sockaddr=b"", flags=None):
        if flags is not None:
            return struct.pack("16sH22x", ifname.encode(), flags)
        return struct.pack("16s16s8x", ifname.encode(), sockaddr)

    def sin(a):
        return struct.pack("HH4s8x", socket.AF_INET, 0, a.packed)

    fcntl.ioctl(s, 0x8916, ifreq(sin(net.ip)))  # SIOCSIFADDR
    fcntl.ioctl(s, 0x891C, ifreq(sin(net.netmask)))  # SIOCSIFNETMASK
    flags = struct.unpack("16sH22x", fcntl.ioctl(s, 0x8913, ifreq(flags=0)))[1]
    fcntl.ioctl(s, 0x8914, ifreq(flags=flags | 1))  # SIOCSIFFLAGS, IFF_UP
    s.close()


def main(argv):
    try:
        if len(argv) == 5 and argv[1] == "bess":
            bess(argv[2], argv[3], float(argv[4]))
        elif len(argv) == 4 and argv[1] == "tap":
            tap(argv[2], argv[3])
        else:
            print("usage: uml-net.py bess SOCKET ADDR SECONDS | tap IFNAME ADDR/N", file=sys.stderr)
            return 64
    except (OSError, ValueError) as e:
        print("uml-net: %s: %s" % (argv[1], e), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
