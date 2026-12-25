# SPDX-License-Identifier: 0BSD
"""The work directory of a check of vm/. It goes away at each end of the check:
a pass, a fault, and a signal, SIGKILL too. VM_KEEP=1 keeps it."""
import contextlib
import os
import shutil
import subprocess
import sys
import tempfile


def remove(d):
    with open("/proc/self/mounts", encoding="utf-8") as f:
        mounts = [m.split()[1] for m in f]
    for m in reversed(mounts):
        if m.startswith(d + "/"):
            subprocess.run(["umount", "-l", m], check=False)
    shutil.rmtree(d, ignore_errors=True)


@contextlib.contextmanager
def workdir(prefix):
    d = tempfile.mkdtemp(prefix=prefix)
    if os.environ.get("VM_KEEP"):
        try:
            yield d
        finally:
            print(f"VM_KEEP: the work directory stays: {d}", file=sys.stderr, flush=True)
        return
    # A process of its own waits for the end of this one, however it comes: the
    # pipe closes. No child gets the write end (PEP 446).
    r, w = os.pipe()
    pid = os.fork()
    if pid == 0:
        os.setsid()
        os.close(w)
        # It must not hold the output of the check open.
        null = os.open(os.devnull, os.O_RDWR)
        for fd in (0, 1, 2):
            os.dup2(null, fd)
        os.read(r, 1)
        remove(d)
        os._exit(0)
    os.close(r)
    try:
        yield d
    finally:
        os.close(w)
        os.waitpid(pid, 0)
        if os.path.exists(d):
            print(f"this work directory cannot be removed: {d}", file=sys.stderr)
