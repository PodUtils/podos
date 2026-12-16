#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Capture one live UML ubd0 COW file. Do not stop or change the guest."""
import argparse
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import select
import stat
import subprocess
import sys
import tempfile

# Linux include/uapi/linux/fs.h: _IOW(0x94, 9, int).
FICLONE = 0x40049409


def require(ok, message):
    if not ok:
        raise ValueError(message)


def identity(s):
    return s.st_dev, s.st_ino


def stamp(s):
    return identity(s), s.st_size, s.st_mtime_ns, s.st_ctime_ns


def open_disk(path):
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    f = os.fdopen(fd, "rb")
    if not stat.S_ISREG(os.fstat(fd).st_mode):
        f.close()
        raise ValueError(f"not a regular disk file: {path}")
    return f


def digest(file):
    file.seek(0)
    h = hashlib.sha256()
    while block := file.read(1024 * 1024):
        h.update(block)
    return h.hexdigest()


class Instance:
    def __init__(self, args):
        self.dir = args.instance.resolve(strict=True)
        self.sock = self.dir / "mconsole"
        self.client = args.mconsole
        self.timeout = args.timeout
        self.pid = self.read_pid()
        self.proc = Path(f"/proc/{self.pid}")
        s = self.sock.lstat()
        require(stat.S_ISSOCK(s.st_mode), f"not a console socket: {self.sock}")
        self.socket_id = identity(s)

    def read_pid(self):
        text = (self.dir / "pid").read_text().strip()
        require(bool(re.fullmatch(r"[1-9][0-9]{0,9}", text)), "invalid UML pid file")
        return int(text)

    def verify(self, pidfd):
        poll = select.poll()
        poll.register(pidfd, select.POLLIN)
        require(not poll.poll(0) and self.read_pid() == self.pid, "UML process changed or exited")
        require(identity(self.sock.lstat()) == self.socket_id, "mconsole socket changed")
        require(os.path.samefile("/proc/self/ns/net", self.proc / "ns/net"),
                "run in the network namespace of the UML process")

    def ask(self, *words):
        try:
            result = subprocess.run([self.client, str(self.sock), *words], stdin=subprocess.DEVNULL,
                                    capture_output=True, timeout=self.timeout, check=False)
        except subprocess.TimeoutExpired as exc:
            raise ValueError(f"mconsole {' '.join(words)} timed out; check the network namespace "
                             "and Unix datagram availability") from exc
        if result.returncode or not result.stdout.startswith(b"OK "):
            detail = os.fsdecode(result.stderr + result.stdout).strip()
            raise ValueError(f"mconsole {' '.join(words)} failed: {detail[:400]}")
        return os.fsdecode(result.stdout[3:].removesuffix(b"\n"))

    def disk(self, pidfd, cow, base):
        self.verify(pidfd)
        cfg = self.ask("config", "ubd0").split(",")
        require(len(cfg) == 2 and all(cfg), "ubd0 must name exactly one COW and one backing file")
        # For a relative name, use the UML process's working directory, not our own.
        paths = [self.proc / "cwd" / p for p in cfg]
        expected = [identity(os.fstat(f.fileno())) for f in (cow, base)]
        require([identity(p.stat()) for p in paths] == expected,
                "ubd0 does not use the supplied COW and backing paths")
        # A configured path can now refer to a replacement file. Require open inodes.
        opened = set()
        for p in (self.proc / "fd").iterdir():
            try:
                opened.add(identity(p.stat()))
            except FileNotFoundError:
                pass
        require(all(i in opened for i in expected), "UML does not hold both supplied disk inodes open")
        self.verify(pidfd)


def capture(args):
    require(re.fullmatch("[0-9a-f]{64}", args.base_sha256), "invalid base SHA-256")
    require(0 < args.timeout <= 60, "mconsole timeout must be greater than 0 and at most 60 s")
    require(not os.path.lexists(args.output), "output already exists")
    instance = Instance(args)
    with os.fdopen(os.pidfd_open(instance.pid), "rb", buffering=0) as pid, \
            open_disk(args.cow) as cow, open_disk(args.base) as base:
        instance.verify(pid.fileno())
        require(instance.ask("version").startswith("Linux "), "not a Linux mconsole response")
        instance.disk(pid.fileno(), cow, base)
        s = os.fstat(base.fileno())
        require(not s.st_mode & 0o222, "use a read-only backing file")
        require(identity(s) != identity(os.fstat(cow.fileno())), "COW is the backing file")
        require(digest(base) == args.base_sha256, "backing file SHA-256 mismatch")
        # The private file is local to the destination filesystem. link() publishes
        # only after verification, and never replaces another operator's checkpoint.
        parent = args.output.parent
        with tempfile.NamedTemporaryFile(dir=parent, prefix=".uml-copy-") as temp:
            try:
                fcntl.ioctl(temp.fileno(), FICLONE, cow.fileno())
            except OSError as exc:
                if exc.errno in (errno.EOPNOTSUPP, errno.ENOTTY, errno.EXDEV, errno.EINVAL):
                    raise ValueError("live capture needs a same-filesystem reflink; "
                                     "no byte-copy fallback is safe here") from exc
                raise
            temp.seek(0)
            require(temp.read(8) == bytes.fromhex("4f4f4f4d00000003"), "not a UML version-3 COW")
            size = os.fstat(temp.fileno()).st_size
            cow_digest = digest(temp)
            instance.disk(pid.fileno(), cow, base)
            require(stamp(s) == stamp(os.fstat(base.fileno())), "backing file changed")
            os.fchmod(temp.fileno(), 0o400)
            os.fsync(temp.fileno())
            os.link(temp.name, args.output)
        fd = os.open(parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        except OSError as exc:
            raise ValueError(f"copy published at {args.output}; directory sync failed: {exc}") from exc
        finally:
            os.close(fd)
        print(json.dumps({"disk": "ubd0", "method": "FICLONE", "cow_sha256": cow_digest,
                          "cow_bytes": size, "base_sha256": args.base_sha256, "base_bytes": s.st_size,
                          "base_mtime_ns": s.st_mtime_ns}, sort_keys=True))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("instance", "cow", "base", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--base-sha256", required=True, help="trusted SHA-256 of the decompressed base")
    parser.add_argument("--mconsole", default="uml_mconsole", help="verified static-pkgs client")
    parser.add_argument("--timeout", type=float, default=4, help="seconds per mconsole query (default: 4)")
    try:
        capture(parser.parse_args())
    except (OSError, ValueError) as exc:
        print(f"uml-checkpoint: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
