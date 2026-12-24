#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""check.py VM-STATE: the checks of vm-state that need no guest.

A disk of 96 MiB changes at random between saves: writes, zeros, parts that
go back to the image, a larger disk. Each state must restore to the same
bytes. A save that is killed at a random moment must leave the state before
it or the new one, and so must one on a full disk. A damaged state, another image and a second program at
the same time must be refused. Exit codes: 0 pass, 1 fail, 64 usage.
"""
import fcntl
import hashlib
import io
import os
import random
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

MIB = 1 << 20

# A program that looks like the kernel of a guest: a map of changed parts in its
# memory (ubd.dirty=). It takes commands: "mark N", "again" (another start: a new
# nonce), and "wait FIFO" (a process that cannot be stopped, as one that waits for
# the disk: Linux does not stop the parent of a vfork()).
GUEST = """
import os, sys
file, size, parts = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
starts = 0
def start():
    global starts, memory
    starts += 1
    memory = os.memfd_create("memory")  # that of the start before stays as it is
    nonce = f"{starts:016x}"
    os.pwrite(memory, nonce.encode() + bytes(parts), 0)
    with open(file + ".new", "w") as f:
        f.write(f"podos-ubd-dirty 1 {os.getpid()} {memory} 0 {parts} 20 {size} {nonce}\\n")
    os.rename(file + ".new", file)
start()
print("ok", flush=True)
for line in sys.stdin:
    word, _, arg = line.strip().partition(" ")
    if word == "mark":
        os.pwrite(memory, b"\\1", 16 + int(arg))
    elif word == "again":
        start()
    elif word == "wait":
        act = [(os.POSIX_SPAWN_OPEN, 9, arg, os.O_RDONLY, 0)]
        if os.fork() == 0:
            os.posix_spawn("/bin/true", ["true"], {}, file_actions=act)
            os._exit(0)
    print("ok", flush=True)
"""


def live(d, tool, image, run, digest):
    """The saves of a guest that runs, with a program that plays its kernel."""
    disk, st, out, dirty, kernel, fifo = (f"{d}/{n}" for n in ("disk", "live", "out", "dirty", "kernel", "fifo"))
    shutil.copyfile(image, disk)
    run("init", image, st, "test-image")
    shutil.copy(os.path.realpath(sys.executable), kernel)
    size = os.path.getsize(disk)
    env = {**os.environ, "PYTHONHOME": sys.base_prefix}
    p = subprocess.Popen([kernel, "-c", GUEST, dirty, str(size), str(size // MIB)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env, start_new_session=True)
    words = ["save", disk, st, "--map", dirty, "--program", kernel]

    def tell(line):
        p.stdin.write(line + "\n")
        p.stdin.flush()
        assert p.stdout.readline() == "ok\n"

    def write(part, mark=True):
        with open(disk, "r+b") as f:
            f.seek(part * MIB)
            f.write(os.urandom(4096))
        if mark:
            tell(f"mark {part}")

    def right(what):
        shutil.copyfile(image, out)
        run("restore", st, out)
        assert digest(out) == digest(disk), what

    try:
        assert p.stdout.readline() == "ok\n"
        assert "read all" in run(*words)
        write(3)
        assert "by the map" in run(*words)
        right("a save by the map")

        # Another start between two saves: the marks before it say nothing.
        write(5, mark=False)
        tell("again")
        assert "read all" in run(*words)
        right("a save after another start")

        # Another start in the middle of a save. The new guest writes a part that the
        # save has read, and then one that it has not: the state must have none, the
        # first or both of them, and never the second one alone.
        with open(disk, "r+b") as f:
            f.write(os.urandom(size))
        tell("again")
        t = time.monotonic()
        run(*words)
        took = time.monotonic() - t
        for k in range(30):
            tell("again")
            can = [digest(disk)]
            with open(disk, "rb") as f:
                f.seek(size - 2 * MIB)
                last = f.read(4096)
            q = subprocess.Popen([tool, *words], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            time.sleep(took * (k + 1) / 31)
            tell("again")
            write(1)
            write(size // MIB - 2)
            can.append(digest(disk))
            with open(disk, "rb") as f:  # the disk with the first of them only
                h = hashlib.file_digest(io.BytesIO(f.read(size - 2 * MIB) + last + f.read()[len(last):]), "sha256")
            can.append(h.hexdigest())
            said = q.communicate()[0]
            shutil.copyfile(image, out)
            run("restore", st, out)
            assert q.returncode or digest(out) in can, f"start {k} in the middle of a save: the state is of two moments: {said}"
        run(*words)
        right("the save after another start in the middle of one")

        # A process that waits for the disk: the limit holds, and nothing is lost.
        os.mkfifo(fifo)
        write(7)
        tell(f"wait {fifo}")
        time.sleep(0.3)
        t = time.monotonic()
        assert "did not stop in time" in run(*words, "--still", "200", want=3)
        assert time.monotonic() - t < 2, "a save with --still 200 took too long"
        os.close(os.open(fifo, os.O_WRONLY))
        time.sleep(0.3)
        assert "by the map" in run(*words, "--still", "5000")
        right("the save after one that was refused")

        # A file that somebody else wrote: it names a file of another process, where
        # marks would be written, or it is a link.
        line = open(dirty).read().split()
        victim = f"{d}/victim"
        with open(victim, "wb") as f:
            f.write(line[8].encode() + b"\1" * (size // MIB))
        before = digest(victim)
        with open(victim, "r+b") as f:
            forged = f"{d}/forged"
            with open(forged, "w") as g:
                g.write(" ".join([*line[:2], str(os.getpid()), str(f.fileno()), *line[4:]]) + "\n")
            assert "no guest runs" in run("save", disk, st, "--map", forged, "--program", kernel, want=1)
        assert digest(victim) == before, "vm-state wrote to a file that a forged map named"
        os.symlink(dirty, f"{d}/link")
        assert "it is no file" in run("save", disk, st, "--map", f"{d}/link", "--program", kernel, want=1)
    finally:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
    assert "no guest runs" in run(*words, want=1)
    print("vm-state check: a guest that runs: the map, another start, another start in the middle of a save, --still with a process that does not stop, a forged map")


def main():
    if len(sys.argv) != 2:
        print(__doc__.splitlines()[0], file=sys.stderr)
        return 64
    tool = os.path.abspath(sys.argv[1])
    d = tempfile.mkdtemp(prefix="vm-state-")
    rnd = random.Random(46)
    image, disk, st, out = (f"{d}/{n}" for n in ("image", "disk", "state", "out"))

    def run(*a, want=0):
        r = subprocess.run([tool, *a], capture_output=True, text=True)
        assert r.returncode == want, f"{a}: exit {r.returncode}, not {want}: {r.stdout}{r.stderr}"
        return r.stdout + r.stderr

    def digest(p):
        with open(p, "rb") as f:
            return hashlib.file_digest(f, "sha256").hexdigest()

    def change(n):
        size = os.path.getsize(disk)
        with open(disk, "r+b") as f, open(image, "rb") as i:
            for _ in range(n):
                at, kind = rnd.randrange(size // 512) * 512, rnd.randrange(4)
                f.seek(at)
                if kind == 0:
                    f.seek(at // MIB * MIB)
                    f.write(bytes(min(MIB, size - f.tell())))
                elif kind == 1:
                    part = at // MIB * MIB
                    i.seek(part)
                    f.seek(part)
                    f.write(i.read(MIB).ljust(min(MIB, size - part), b"\0"))
                else:
                    f.write(rnd.randbytes(min(rnd.randrange(1, 300) * 512, size - at)))

    def restored():
        shutil.copyfile(image, out)
        run("restore", st, out)
        return digest(out)

    try:
        with open(image, "wb") as f:
            f.truncate(96 * MIB)
            for p in rnd.sample(range(96), 40):
                f.seek(p * MIB + rnd.randrange(MIB // 2))
                f.write(rnd.randbytes(100000))
        shutil.copyfile(image, disk)
        run("save", disk, st, want=1)
        run("init", image, st, "test-image")
        run("init", image, st, "test-image", want=1)
        run("restore", st, disk, want=1)

        for k in range(30):
            change(rnd.randrange(12))
            if k == 15:
                os.truncate(disk, 130 * MIB + 4096)
            run("save", disk, st)
            assert restored() == digest(disk), f"round {k}: the restored disk differs"
            run("verify", st)
        assert "0 MiB changed" in run("save", disk, st)
        names = subprocess.run(["find", st, "-type", "f"], capture_output=True, text=True).stdout.split()
        held = int(re.search(r"\((\d+) with data", run("show", st))[1])
        assert len(names) == held + 3, f"{len(names)} files for {held} parts"
        print(f"vm-state check: 30 changes: each state restores the same bytes ({held} parts held)")

        change(20)
        t = time.monotonic()
        run("save", disk, st)
        t = time.monotonic() - t
        both = [0, 0]
        for k in range(80):
            old = digest(disk)
            change(20)
            new = digest(disk)
            p = subprocess.Popen([tool, "save", disk, st], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(t * (0.2 + 1.1 * rnd.random()))
            p.kill()
            p.wait()
            run("verify", st)
            r = restored()
            assert r in (old, new), f"kill {k}: the state is neither the old nor the new one"
            both[r == new] += 1
            t *= 0.9 if r == new else 1.1  # half of the kills early, also on a busy host
            run("save", disk, st)
            assert restored() == new, f"kill {k}: the next save is wrong"
        assert min(both) > 5, f"the kills came too early or too late: {both}"
        print(f"vm-state check: 80 kills: {both[0]} left the old state, {both[1]} the new one, the next save is right")

        part = next(n for n in names if "/parts/" in n and os.path.exists(n))
        keep = open(part, "rb").read()
        for what, b in (("changed", bytes([keep[0] ^ 1]) + keep[1:]), ("short", keep[:-1]), ("missing", None)):
            os.unlink(part) if b is None else open(part, "wb").write(b)
            run("verify", st, want=2)
            shutil.copyfile(image, out)
            run("restore", st, out, want=2)
            assert os.path.getsize(out) == 0, f"a disk from a {what} part can start"
            open(part, "wb").write(keep)
        m = f"{st}/manifest"
        keep = open(m).read()
        open(m, "w").write(keep.replace("generation ", "generation 1", 1))
        run("show", st, want=2)
        open(m, "w").write(keep)
        shutil.copyfile(disk, out)
        assert "not the unmodified image test-image" in run("restore", st, out, want=2)
        assert digest(out) == digest(disk), "a refused disk changed"
        with open(f"{st}/lock") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            assert "another vm-state" in run("verify", st, want=1)
        run("verify", st)
        print("vm-state check: damage, another image and a second program are refused")

        live(d, tool, image, run, digest)

        # A full disk of the host: the save fails, the old state holds.
        small = f"{d}/small"
        os.mkdir(small)
        if subprocess.run(["mount", "-t", "tmpfs", "-o", "size=60m", "small", small], capture_output=True).returncode:
            print("vm-state check: a full disk of the host: skipped (no right to mount)")
        else:
            try:
                st = f"{small}/state"
                shutil.copyfile(image, disk)
                run("init", image, st, "test-image")
                change(8)
                run("save", disk, st)
                old = digest(disk)
                with open(disk, "r+b") as f:
                    for p in range(90):
                        f.seek(p * MIB)
                        f.write(rnd.randbytes(MIB))
                assert "space" in run("save", disk, st, want=1)
                run("verify", st)
                assert restored() == old, "a save on a full disk changed the state"
                shutil.copyfile(image, disk)
                change(3)
                run("save", disk, st)
                assert restored() == digest(disk), "the save after a full disk is wrong"
            finally:
                subprocess.run(["umount", small], check=True)
            print("vm-state check: a full disk of the host: the save fails, the old state holds, the next save is right")
    finally:
        shutil.rmtree(d)
    print("vm-state check: pass")
    return 0


if __name__ == "__main__":
    sys.exit(main())
