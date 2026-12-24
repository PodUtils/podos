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
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time

MIB = 1 << 20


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

        took = []
        for _ in range(3):  # one save can be slow on a busy host
            change(20)
            t = time.monotonic()
            run("save", disk, st)
            took.append(time.monotonic() - t)
        t = sorted(took)[1]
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
