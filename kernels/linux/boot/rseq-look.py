#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""rseq-look.py PROGRAM: ask the host for the rseq registration of each thread
of each process that runs PROGRAM (PTRACE_GET_RSEQ_CONFIGURATION).

The host writes to the rseq area of a thread when the thread changes its CPU
or goes on after a stop. In uml-inproc the memory of such an area can belong to
the guest by then, so no thread of the kernel may have one (check-inproc.sh).
Exit codes: 0 no thread is registered, 1 a thread is, 2 no thread could be
asked (a host with kernel.yama.ptrace_scope=1 allows it only to root), 64 usage.
"""
import ctypes
import glob
import os
import struct
import sys

SEIZE, INTERRUPT, DETACH, GET_RSEQ, EVENT_STOP, WALL = 0x4206, 0x4207, 17, 0x420F, 128, 0x40000000


def main():
    if len(sys.argv) != 2:
        print("usage: rseq-look.py PROGRAM", file=sys.stderr)
        return 64
    ptrace = ctypes.CDLL(None, use_errno=True).ptrace
    ptrace.restype = ctypes.c_long
    ptrace.argtypes = [ctypes.c_long, ctypes.c_long, ctypes.c_void_p, ctypes.c_void_p]
    want = os.stat(sys.argv[1])
    asked = registered = 0
    for task in glob.glob("/proc/[0-9]*/task/[0-9]*"):
        tid = int(task.split("/")[4])
        try:
            exe = os.stat(f"{task}/exe")
            if (exe.st_dev, exe.st_ino) != (want.st_dev, want.st_ino) or ptrace(SEIZE, tid, None, None):
                continue
            ptrace(INTERRUPT, tid, None, None)
            status = os.waitpid(tid, WALL)[1]
        except OSError:
            continue  # the thread has ended
        b = ctypes.create_string_buffer(24)
        if ptrace(GET_RSEQ, tid, ctypes.c_void_p(24), ctypes.cast(b, ctypes.c_void_p)) > 0:
            asked += 1
            registered += struct.unpack_from("Q", b)[0] != 0
        # The thread can stand before a signal that it just gets, and for this
        # kernel a system call of the guest is one (SIGSYS): hand it over.
        signal = 0 if status >> 16 == EVENT_STOP else os.WSTOPSIG(status)
        ptrace(DETACH, tid, None, ctypes.c_void_p(signal))
    print(f"{asked} host threads, {registered} with an rseq area")
    return 2 if not asked else 1 if registered else 0


if __name__ == "__main__":
    sys.exit(main())
