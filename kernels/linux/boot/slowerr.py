#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""slowerr.py [--both] LOG PROGRAM WORD...: a power-off while nobody reads stderr.

Starts the UML kernel PROGRAM with stdout in LOG and stderr in a pipe. When the
guest runs (sigload.c), it fills the pipe, sends SIGTERM, and reads the pipe
3 s later. So the kernel waits at the end of its exit, in a write to stderr
with the lock of that stream held, for as long as a loaded host can keep it
there. No other CPU may run guest code then: it would panic and stop the CPU
that exits, and nothing would end the process (T-161). Exit codes: 0 the
kernel ended with 0 in 15 s, 1 it did not, 64 usage. A kernel that does not end
stays: the caller looks at it and ends it (its PID is the last word of stdout).

--both: no signal. The guest itself powers off and panics at the same time, on two
CPUs ("sigload both:US"). It must end with 0 (the power-off was first) or with 11
(the panic was), and not with the SIGKILL that is the last way out (T-195).
"""
import os
import signal
import subprocess
import sys
import time


def wait_for(what, seconds):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if what():
            return True
        time.sleep(0.05)
    return False


def main(argv):
    both = argv[1:2] == ["--both"]
    if both:
        del argv[1]
    if len(argv) < 3:
        print(__doc__.splitlines()[0], file=sys.stderr)
        return 64
    r, w = os.pipe()
    with open(argv[1], "wb") as log:
        p = subprocess.Popen(argv[2:], stdin=subprocess.DEVNULL, stdout=log, stderr=w)

    def seen():
        with open(argv[1], "rb") as f:
            return b"sigload: init runs" in f.read() or p.poll() is not None

    # The messages of the start must not fill the pipe: read them.
    os.set_blocking(r, False)

    def started():
        try:
            os.read(r, 65536)
        except BlockingIOError:
            pass
        return seen()

    if not wait_for(started, 60) or p.poll() is not None:
        print("slowerr: the guest did not start", p.pid)
        return 1
    # A second open: O_NONBLOCK must not reach the kernel.
    fill = os.open("/proc/self/fd/%d" % w, os.O_WRONLY | os.O_NONBLOCK)
    os.close(w)
    try:
        while True:
            os.write(fill, b"\0")
    except BlockingIOError:
        pass
    os.close(fill)
    if not both:
        p.send_signal(signal.SIGTERM)
    time.sleep(3)
    end = time.monotonic() + 12
    while time.monotonic() < end and p.poll() is None:
        try:
            os.read(r, 65536)
        except BlockingIOError:
            pass
        time.sleep(0.05)
    if p.poll() is None:
        print("slowerr: the kernel did not end in 15 s after %s" % ("a power-off with a panic" if both else "SIGTERM"), p.pid)
        return 1
    if p.returncode not in ((0, 11) if both else (0,)):
        print("slowerr: the kernel ended with %d, not %s" % (p.returncode, "0 or 11" if both else "0"), p.pid)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
