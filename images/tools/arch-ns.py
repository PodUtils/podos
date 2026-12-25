#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Run a command as root of a new user, mount and PID namespace that runs
the programs of another architecture through qemu-user.

    arch-ns.py arm64|amd64 COMMAND [ARGUMENT...]

Linux 6.7 and later keep one binfmt_misc table for each user namespace that
mounts it. So the handler is private to the command: the table of the host
does not change, and the host needs no qemu. The user namespace maps the
ids 0 to 65535 to themselves; that needs root (a privileged container, of a
rootless docker too).
On a host of that architecture the command runs with no handler.
Exit codes: the exit code of the command, 69 when the host cannot do this.
"""
import ctypes
import os
import platform
import signal
import sys

# Debian name: the name of the machine (uname, qemu) and e_machine.
ARCHES = {"arm64": ("aarch64", rb"\xb7"), "amd64": ("x86_64", rb"\x3e")}


def handler(machine, number):
    """The line for binfmt_misc: the ELF header of a program of the machine
    (64-bit, little-endian, ET_EXEC or ET_DYN). The flag F opens the static
    interpreter now, so that a chroot needs no copy of it."""
    return (rb":qemu-" + machine.encode() + rb":M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00"
            + number + rb"\x00:\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:"
            + b"/usr/bin/qemu-" + machine.encode() + b":F")


libc = ctypes.CDLL(None, use_errno=True)


def die(text):
    print(f"arch-ns.py: {text}", file=sys.stderr)
    os._exit(69)


def mount(source, target, fstype, flags=0):
    if libc.mount(source.encode(), target.encode(), fstype.encode() if fstype else None, flags, None):
        die(f"mount {target}: {os.strerror(ctypes.get_errno())}")


def identity(path):
    """The ids 0 to 65535 to themselves, with one line for each range of the map of this
    namespace: a line that spans two of them is refused (rootless docker has four)."""
    out = []
    with open(path) as f:
        for first, _, count in (map(int, line.split()) for line in f):
            end = min(first + count, 65536)
            if first < end:
                out.append((first, first, end - first))
    if sum(n for _, _, n in out) != 65536:
        die(f"{path} does not have the ids 0 to 65535")
    return "".join("%d %d %d\n" % x for x in out)


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ARCHES:
        print(__doc__, file=sys.stderr)
        sys.exit(64)
    machine, number = ARCHES[sys.argv[1]]
    ready_r, ready_w = os.pipe()
    mapped_r, mapped_w = os.pipe()
    child = os.fork()
    if child == 0:
        os.close(ready_r)
        os.close(mapped_w)
        os.unshare(os.CLONE_NEWUSER | os.CLONE_NEWNS | os.CLONE_NEWPID)
        os.write(ready_w, b"1")
        if os.read(mapped_r, 1) != b"1":
            os._exit(69)
        os.setresgid(0, 0, 0)
        os.setresuid(0, 0, 0)
        pid = os.fork()  # The first process of the PID namespace.
        if pid:
            _, status = os.waitpid(pid, 0)
            os._exit(os.waitstatus_to_exitcode(status) & 255)
        libc.prctl(1, signal.SIGKILL)
        mount("none", "/", None, 0x4000 | 0x40000)  # MS_REC | MS_PRIVATE
        mount("proc", "/proc", "proc")
        if platform.machine() != machine:
            mount("binfmt_misc", "/proc/sys/fs/binfmt_misc", "binfmt_misc")
            try:
                with open("/proc/sys/fs/binfmt_misc/register", "wb", buffering=0) as f:
                    f.write(handler(machine, number))
            except OSError as e:
                die(f"cannot register qemu-{machine}: {e} (needs Linux 6.7 or later)")
        os.execvp(sys.argv[2], sys.argv[2:])
    os.close(ready_w)
    os.close(mapped_r)
    if os.read(ready_r, 1) != b"1":
        die("cannot make a user namespace")
    try:
        for name in ("uid_map", "gid_map"):
            lines = identity(f"/proc/self/{name}")
            with open(f"/proc/{child}/{name}", "w") as f:
                f.write(lines)
    except OSError as e:
        os.kill(child, signal.SIGKILL)
        die(f"cannot map the ids: {e} (needs root)")
    os.write(mapped_w, b"1")
    _, status = os.waitpid(child, 0)
    sys.exit(os.waitstatus_to_exitcode(status) & 255)


main()
