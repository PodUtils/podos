#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""A character device whose ioctl() waits, with no privilege: a terminal with a writer
that is stuck. ioctl(TCXONC, TCIOFF) waits for that writer.

  waitdev.py LOG TEXT

It prints the path of the device. When the file LOG has TEXT, it reads the terminal
empty: the writer ends, and so does the ioctl(). It ends after 120 s in each case.
"""
import os
import pty
import sys
import termios
import threading
import time

main, end = pty.openpty()
mode = termios.tcgetattr(end)
mode[1] &= ~termios.OPOST
mode[3] &= ~(termios.ICANON | termios.ECHO)
termios.tcsetattr(end, termios.TCSANOW, mode)
threading.Thread(target=os.write, args=(end, b"x" * (1 << 18)), daemon=True).start()
time.sleep(0.5)
print(os.ttyname(end), flush=True)
stop = time.monotonic() + 120
while time.monotonic() < stop:
    try:
        with open(sys.argv[1], "rb") as f:
            if sys.argv[2].encode() in f.read():
                break
    except OSError:
        pass
    time.sleep(0.1)
threading.Thread(target=lambda: [os.read(main, 65536) for _ in iter(int, 1)], daemon=True).start()
time.sleep(max(0, stop - time.monotonic()))
