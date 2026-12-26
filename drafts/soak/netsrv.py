#!/usr/bin/env python3
"""netsrv.py: in the guest. TCP 9000: "GET BYTES SECONDS" sends pieces (length, data) until one of both is reached, then length 0 and the SHA-256;
"PUT" takes pieces the same way and answers with the SHA-256; "PING" answers. UDP 9001: "FLOOD SECONDS" sends datagrams back at full speed."""
import hashlib, os, socket, struct, threading, time
B = os.urandom(8 << 20)


def need(c, n):
    b = bytearray()
    while len(b) < n:
        d = c.recv(min(n - len(b), 1 << 20))
        if not d:
            raise OSError("closed")
        b += d
    return b


def one(c):
    try:
        line = b""
        while not line.endswith(b"\n"):
            line += need(c, 1)
        w = line.split()
        if w[0] == b"PING":
            c.sendall(b"PONG")
        elif w[0] == b"GET":
            n, end, h, at = int(w[1]), time.monotonic() + float(w[2]), hashlib.sha256(), int.from_bytes(os.urandom(2), "big")
            while n > 0 and time.monotonic() < end:
                d = memoryview(B)[at:at + min(n, 262144)]
                at = (at + 262147) % (len(B) - 262144)
                h.update(d); c.sendall(struct.pack(">I", len(d))); c.sendall(d); n -= len(d)
            c.sendall(struct.pack(">I", 0) + h.digest())
        elif w[0] == b"PUT":
            h = hashlib.sha256()
            while True:
                n = struct.unpack(">I", need(c, 4))[0]
                if not n:
                    break
                h.update(need(c, n))
            c.sendall(h.digest())
    except (OSError, IndexError, ValueError):
        pass
    finally:
        c.close()


def udp():
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.bind(("", 9001))
    while True:
        d, who = u.recvfrom(100)
        end, n = time.monotonic() + float(d.split()[1]), 0
        while time.monotonic() < end:
            for _ in range(64):
                try:
                    u.sendto(struct.pack(">Q", n) + B[:1392], who)
                except OSError:
                    time.sleep(0.001)
                n += 1


threading.Thread(target=udp, daemon=True).start()
s = socket.create_server(("", 9000), backlog=64)
while True:
    try:
        c, _ = s.accept(); c.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1); threading.Thread(target=one, args=(c,), daemon=True).start()
    except OSError:
        time.sleep(0.1)
