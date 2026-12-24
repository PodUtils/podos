# SPDX-License-Identifier: 0BSD
import errno
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import time
from pathlib import Path

BLOCK = 256 * 1024
META = 4 * 1024 * 1024


class Fault(Exception):
    def __init__(self, code, detail):
        super().__init__(detail)
        self.code = code


def invalid(detail):
    raise Fault("archive", detail)


told = 0.0


def tick(what, done=0, total=0):
    """Say how far a long step is, at most once in a second. For the host it is also the sign of life."""
    global told
    if time.monotonic() - told < 1:
        return
    told = time.monotonic()
    print(f"@ {what}"+(f" {min(99, done*100//total)}" if total else ""), file=sys.stderr, flush=True)


def tool(args, what, done=lambda: 0, total=0, **streams):
    """Run a program to its end, with ticks. The result is its exit code. A full disk is an error of its own."""
    # In memory: on a full disk no file takes the words.
    with os.fdopen(os.memfd_create("words"), "w+b") as words:
        with subprocess.Popen(args, stderr=words, env={**os.environ, "LC_ALL": "C"}, **streams) as p:
            while (rc := p.poll()) is None:
                try:
                    p.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    tick(what, done(), total)
        words.seek(0)
        if rc and os.strerror(errno.ENOSPC).encode() in words.read(META):
            raise OSError(errno.ENOSPC, args[0])
        return rc


def copy(source, target, count=None, what="", total=0):
    digest = hashlib.sha256()
    done = 0
    while count is None or count:
        block = source.read(BLOCK if count is None else min(count, BLOCK))
        if not block:
            if count:
                invalid("The archive ended inside a file.")
            break
        target.write(block)
        digest.update(block)
        done += len(block)
        if what:
            tick(what, done, total)
        if count is not None:
            count -= len(block)
    return digest.hexdigest()


def unpack(path, work, name):
    with path.open("rb") as f:
        head = f.read(6)
    for magic, program in [(b"\x1f\x8b", "gzip"), (b"\xfd7zXZ", "xz"),
                        (b"\x28\xb5\x2f\xfd", "zstd"), (b"BZh", "bzip2")]:
        if head.startswith(magic):
            out = work / name
            args = [program, "-dc"]
            if program == "xz":
                args.append("--memlimit-decompress=96MiB")
            with path.open("rb") as src, out.open("wb") as dst:
                # The program reads with the position of this file.
                rc = tool(args, "unpack", lambda: os.lseek(src.fileno(), 0, os.SEEK_CUR), path.stat().st_size, stdin=src, stdout=dst)
            if rc:
                invalid("Decompression failed: the file is damaged or not complete.")
            return out
    return path


class Header(tarfile.TarInfo):
    def _proc_member(self, archive):
        if self.size < 0:
            invalid("A tar member has a negative size.")
        if self.type in (b"x", b"g", b"L", b"K", b"X") and self.size > META:
            invalid("A tar extension header exceeds the metadata limit.")
        if self.type == b"S":
            invalid("GNU sparse tar members are unsupported.")
        return super()._proc_member(archive)


def name(value):
    if value.startswith("/") or ".." in value.split("/") or "\0" in value:
        invalid("An archive path is outside the root.")
    parts = [s for s in value.split("/") if s not in ("", ".")]
    raw = os.fsencode("/".join(parts))
    if len(raw) > 4095 or any(len(os.fsencode(p)) > 255 for p in parts):
        invalid("An archive path is too long.")
    return raw


def members(path):
    size = path.stat().st_size
    with tarfile.open(path, "r:", tarinfo=Header) as archive:
        while (item := archive.next()) is not None:
            if item.sparse is not None or item.type not in (b"0", b"\0", b"1", b"2", b"3", b"4", b"5", b"6"):
                invalid("The tar contains an unsupported member type.")
            if item.size < 0 or archive.offset > size:
                invalid("The tar ended inside a file.")
            if not item.isreg() and item.size:
                invalid("A special file has an invalid size.")
            if any("overlay." in k and k.startswith(("SCHILY.xattr.", "LIBARCHIVE.xattr.")) for k in item.pax_headers):
                invalid("The archive contains private overlay attributes.")
            tick("look", archive.offset, size)
            yield name(item.name), item
            archive.members.clear()
        archive.fileobj.seek(archive.offset)
        if archive.fileobj.read(1024) != bytes(1024):
            invalid("The tar has no complete end marker.")
        while block := archive.fileobj.read(BLOCK):
            if block.strip(b"\0"):
                invalid("The tar has data after its end marker.")


# The names at the top of a saved container image, old and new.
SAVED = re.compile(rb"blobs|repositories|oci-layout|[^/]*\.json|[0-9a-f]{64}(\.tar)?")


class Archive:
    """Index only container member offsets. Member paths never reach the host filesystem."""

    def __init__(self, db, path):
        self.db = db
        self.path = path
        db.execute("create table entries(name blob primary key, start integer, size integer)")
        self.duplicates = False
        for key, item in members(path):
            # A whole Linux has thousands of files, and its first ones say what it is.
            if key and not SAVED.fullmatch(key.split(b"/")[0]):
                db.execute("delete from entries")
                return
            if item.isreg():
                cur = db.execute("insert or ignore into entries values(?,?,?)",
                                 (key, item.offset_data, item.size))
                self.duplicates |= not cur.rowcount

    def has(self, key):
        return self.db.execute("select 1 from entries where name=?", (name(key),)).fetchone()

    def get(self, key, target=None):
        row = self.db.execute("select start,size from entries where name=?", (name(key),)).fetchone()
        if row is None:
            invalid("The container archive is missing a member.")
        start, length = row
        if target is None and length > META:
            invalid("The image metadata exceeds the size limit.")
        with self.path.open("rb") as f:
            f.seek(start)
            if target is None:
                return f.read(length)
            with target.open("wb") as dst:
                return copy(f, dst, length)


def record(item):
    fields = ("mode", "uid", "gid", "mtime", "type", "linkname", "size", "devmajor", "devminor", "pax_headers")
    values = {k: getattr(item, k) for k in fields}
    values["type"] = item.type.decode("ascii")
    # tarfile has already applied these fields. A renamed link needs fresh ones.
    values["pax_headers"] = {k: v for k, v in item.pax_headers.items()
                             if k not in ("path", "linkpath", "size")}
    return json.dumps(values)


def header(path, data):
    info = tarfile.TarInfo(os.fsdecode(path) or ".")
    fields = json.loads(data)
    fields["type"] = fields["type"].encode("ascii")
    for key, val in fields.items():
        setattr(info, key, val)
    return info
