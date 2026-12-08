# SPDX-License-Identifier: 0BSD
# The host side of the host-loopback check (loopback-check.sh).
#
#   python3 -I loopback-peer.py PORTFILE SECONDS
#
# It listens on 127.0.0.1 (a free port P1), takes a free port P2 for the
# hostfwd rule, and writes "P1 P2" to PORTFILE. It sends "podos-host" to
# each connection on P1 and prints "peer: accept" for each. It connects to
# 127.0.0.1:P2 again and again until it reads "podos-guest" (the guest
# listens behind the hostfwd rule), answers "ack", and prints
# "peer: forward ok". It stops after SECONDS with "peer: forward fail" if
# no greeting came.
import os
import socket
import sys
import threading
import time


def serve(ls):
    while True:
        try:
            c, _ = ls.accept()
        except OSError:
            return
        print("peer: accept", flush=True)
        try:
            c.sendall(b"podos-host\n")
            time.sleep(1)
        finally:
            c.close()


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: loopback-peer.py PORTFILE SECONDS")
    portfile, seconds = sys.argv[1], float(sys.argv[2])
    ls = socket.socket()
    ls.bind(("127.0.0.1", 0))
    ls.listen(8)
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p2 = s.getsockname()[1]
    s.close()
    threading.Thread(target=serve, args=(ls,), daemon=True).start()
    with open(portfile + ".tmp", "w") as f:
        f.write(f"{ls.getsockname()[1]} {p2}\n")
    # Rename: the reader sees the whole line or no file.
    os.rename(portfile + ".tmp", portfile)
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        try:
            with socket.create_connection(("127.0.0.1", p2), timeout=2) as c:
                c.settimeout(10)
                if c.recv(64).startswith(b"podos-guest"):
                    c.sendall(b"ack\n")
                    time.sleep(1)
                    print("peer: forward ok", flush=True)
                    return
        except OSError:
            pass
        time.sleep(0.5)
    print("peer: forward fail", flush=True)


main()
