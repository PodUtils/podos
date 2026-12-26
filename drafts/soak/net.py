"""net.py: the client of netsrv.py on the host"""
import hashlib, os, socket, struct, time
TCP, UDP = ("127.0.0.1", 2243), ("127.0.0.1", 2244)
B = os.urandom(8 << 20)


class Wrong(Exception):
    pass


def need(c, n):
    b = bytearray()
    while len(b) < n:
        d = c.recv(min(n - len(b), 1 << 20))
        if not d:
            raise OSError("closed")
        b += d
    return b


def get(n, secs, wait=75):
    h, got = hashlib.sha256(), 0
    with socket.create_connection(TCP, timeout=wait) as c:
        c.sendall(b"GET %d %f\n" % (n, secs))
        while True:
            k = struct.unpack(">I", need(c, 4))[0]
            if not k:
                break
            if k > 262144:
                raise Wrong("a piece of %d bytes after %d" % (k, got))
            h.update(need(c, k)); got += k
        if need(c, 32) != h.digest():
            raise Wrong("download of %d bytes: other hash" % got)
    return got


def put(n, wait=75):
    h, sent = hashlib.sha256(), 0
    with socket.create_connection(TCP, timeout=wait) as c:
        c.sendall(b"PUT\n"); at = int.from_bytes(os.urandom(2), "big")
        while sent < n:
            d = memoryview(B)[at:at + min(n - sent, 262144)]
            at = (at + 262147) % (len(B) - 262144)
            h.update(d); c.sendall(struct.pack(">I", len(d))); c.sendall(d); sent += len(d)
        c.sendall(struct.pack(">I", 0))
        if need(c, 32) != h.digest():
            raise Wrong("upload of %d bytes: other hash" % sent)
    return sent


def ping(wait=1.0):
    try:
        with socket.create_connection(TCP, timeout=wait) as c:
            c.sendall(b"PING\n")
            return need(c, 4) == b"PONG"
    except OSError:
        return False


def flood(secs):        # the guest sends UDP; what arrives is counted and dropped
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.settimeout(1); u.sendto(b"FLOOD %f" % secs, UDP)
    end, n = time.monotonic() + secs + 1, 0
    while time.monotonic() < end:
        try:
            u.recv(2048); n += 1
        except OSError:
            pass
    return n
