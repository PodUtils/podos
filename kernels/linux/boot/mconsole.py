#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""mconsole.py SOCKET COMMAND: ask a running UML guest, as uml_mconsole does.

SOCKET is UML_DIR/UMID/mconsole. The answer goes to the output. Exit codes: 0
done, 1 the guest refused the command, 64 usage.
"""
import os
import socket
import struct
import sys

if len(sys.argv) != 3:
    print(__doc__.splitlines()[0], file=sys.stderr)
    sys.exit(64)
path, command = sys.argv[1], sys.argv[2].encode()
own = path + ".check"
s = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
s.settimeout(20)
s.bind(own)
try:
    s.sendto(struct.pack("III", 0xCAFEBABE, 2, len(command)) + command.ljust(512, b"\0"), path)
    answer = s.recv(12 + 4096)
finally:
    os.unlink(own)
err, _, n = struct.unpack("III", answer[:12])
print(answer[12 : 12 + n].split(b"\0")[0].decode(errors="replace"))
sys.exit(1 if err else 0)
