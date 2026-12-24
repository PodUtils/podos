#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
# What each thread of a UML kernel does, for a boot that does not end.
#
#   umlstack.py PID [IMAGE]
#
# For PID and each of its child processes (the stubs): the state, the host
# function where it sleeps, and the host system call. For each thread of PID
# also the words of its stack that point behind a call in the kernel text, with
# the symbols of IMAGE (default: /proc/PID/exe). The list can name old calls
# whose words are still on the stack. A thread that runs has no stack here: two
# samples show if it goes on. It changes nothing, and needs no debugger.
# Exit codes: 0 done, 1 no such process, 64 usage.
import bisect
import os
import re
import struct
import sys
import time

DEPTH = 24


def symbols(path):
    """The sorted (address, name) of the functions of a 64-bit ELF file."""
    with open(path, "rb") as f:
        d = f.read()
    shoff, (shentsize, shnum) = struct.unpack_from("<Q", d, 40)[0], struct.unpack_from("<HH", d, 58)
    heads = [struct.unpack_from("<IIQQQQIIQQ", d, shoff + i * shentsize) for i in range(shnum)]
    out = []
    for h in heads:
        if h[1] != 2:  # SHT_SYMTAB
            continue
        names = heads[h[6]][4]
        for o in range(h[4], h[4] + h[5], 24):
            name, info, _, shndx, value, _ = struct.unpack_from("<IBBHQQ", d, o)
            if info & 15 == 2 and shndx:
                end = d.index(b"\0", names + name)
                out.append((value, d[names + name : end].decode()))
    return sorted(out)


def text(pid):
    with open("/proc/%d/maps" % pid) as f:
        r = [ln.split(None, 5) for ln in f]
    exe = os.readlink("/proc/%d/exe" % pid)
    return [tuple(int(x, 16) for x in p[0].split("-")) for p in r if "x" in p[1] and len(p) > 5 and p[5].strip() == exe]


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError as e:
        return "(%s)" % e.strerror


def stack(pid, sp, ranges, syms):
    keys = [s[0] for s in syms]
    out = []
    with open("/proc/%d/mem" % pid, "rb", 0) as m:
        try:
            m.seek(sp)
            words = m.read(16384)
        except (OSError, ValueError) as e:
            return ["(no stack: %s)" % e]
        for (w,) in struct.iter_unpack("<Q", words[: len(words) & ~7]):
            if not any(a < w < b for a, b in ranges):
                continue
            m.seek(w - 7)
            c = m.read(7)
            # call rel32; call through a register or through memory
            if c[2] != 0xE8 and not any(c[i] == 0xFF and c[i + 1] >> 3 & 7 == 2 for i in (0, 1, 3, 4, 5)):
                continue
            i = bisect.bisect_right(keys, w) - 1
            out.append("%s+%#x" % (syms[i][1], w - keys[i]) if i >= 0 else hex(w))
            if len(out) == DEPTH:
                break
    return out


def threads(pid):
    try:
        return sorted(int(t) for t in os.listdir("/proc/%d/task" % pid))
    except OSError:
        return []


def show(pid, ranges, syms):
    for t in threads(pid):
        d = "/proc/%d/task/%d/" % (pid, t)
        st, call = re.sub(r"^.*\) ", "", read(d + "stat")).split(), read(d + "syscall")
        sig = " ".join(re.findall(r"(?:SigPnd|ShdPnd|SigBlk):\t\w+", read(d + "status")))
        print("thread %d %s: state %s, CPU ticks %s+%s, %s, syscall %s, %s" % (
            t, read(d + "comm"), st[0], *(st[11:13] if len(st) > 12 else "??"), read(d + "wchan"), call, sig.replace("\t", " ")))
        w = call.split()
        if syms and len(w) >= 3 and w[-2].startswith("0x"):
            print("    " + " < ".join(stack(pid, int(w[-2], 16), ranges, syms)))


def main(argv):
    if len(argv) not in (2, 3) or not argv[1].isdigit():
        print("usage: umlstack.py PID [IMAGE]", file=sys.stderr)
        return 64
    pid = int(argv[1])
    try:
        ranges, syms = text(pid), symbols(argv[2] if len(argv) == 3 else "/proc/%d/exe" % pid)
    except (OSError, struct.error, ValueError) as e:
        print("umlstack: %d: %s" % (pid, e), file=sys.stderr)
        return 1
    for sample in (1, 2):
        print("sample %d" % sample)
        show(pid, ranges, syms)
        for c in read("/proc/%d/task/%d/children" % (pid, pid)).split():
            if c.isdigit():
                show(int(c), [], [])
        sys.stdout.flush()
        if sample == 1:
            time.sleep(1)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
