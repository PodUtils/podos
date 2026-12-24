# SPDX-License-Identifier: 0BSD
import io
import os
import tarfile
from pathlib import Path
from archive import header, invalid, members, name, record, tick


class Tree:
    def __init__(self, db):
        self.db = db
        db.executescript("""
            create table inode(meta text, src text, start integer);
            create table tree(path blob primary key, ino integer, kind blob, gen integer);
            create table removals(path blob primary key);
        """)
        self.gen = 0

    def entry(self, key):
        return self.db.execute("select ino,kind from tree where path=?", (key,)).fetchone()

    def inode(self, item, src=None):
        return self.db.execute("insert into inode values(?,?,?)",
                               (record(item), str(src) if src else None, item.offset_data)).lastrowid

    def put(self, key, ino, kind):
        self.db.execute("insert or replace into tree values(?,?,?,?)", (key, ino, kind, self.gen))

    def erase(self, key, children_only=False):
        if not children_only:
            self.db.execute("delete from tree where path=?", (key,))
        if not key:
            self.db.execute("delete from tree where path!=?", (b"",))
        else:
            self.db.execute("delete from tree where path>=? and path<?", (key+b"/", key+b"0"))

    def parents(self, key):
        parent = b""
        for part in key.split(b"/")[:-1]:
            parent = b"/".join(filter(None, (parent, part)))
            row = self.entry(parent)
            if row is None:
                item = tarfile.TarInfo()
                item.type, item.mode = tarfile.DIRTYPE, 0o755
                self.put(parent, self.inode(item), item.type)
            elif row[1] != tarfile.DIRTYPE:
                invalid("A tar member has a parent that is not a directory.")

    def layer(self, path, oci):
        self.gen += 1
        self.db.execute("delete from removals")
        # OCI removes lower entries before applying any additions in this layer.
        if oci:
            for key, item in members(path):
                parent, _, leaf = key.rpartition(b"/")
                if not leaf.startswith(b".wh."):
                    continue
                if not item.isreg() or item.size:
                    invalid("A container whiteout has an invalid type or size.")
                if leaf == b".wh..wh..opq":
                    self.erase(parent, True)
                else:
                    child = leaf[4:]
                    if child in (b"", b".", b".."):
                        invalid("A container whiteout has an invalid name.")
                    self.erase(b"/".join(filter(None, (parent, child))))
                self.db.execute("insert or ignore into removals values(?)", (key,))
        for key, item in members(path):
            if oci and key.rsplit(b"/", 1)[-1].startswith(b".wh."):
                continue
            self.parents(key)
            if not key and not item.isdir():
                invalid("The archive root must be a directory.")
            if item.islnk():
                row = self.entry(name(item.linkname))
                if row is None or row[1] == tarfile.DIRTYPE:
                    invalid("A hard link has no earlier file target.")
                ino, kind = row
            else:
                ino, kind = self.inode(item, path), item.type
            old = self.entry(key)
            if old and old[1] == tarfile.DIRTYPE and kind != tarfile.DIRTYPE:
                self.erase(key)
            self.put(key, ino, kind)

    def lookup(self, key):
        parts, resolved = key.split(b"/"), []
        links = 0
        while parts:
            part = parts.pop(0)
            if part in (b"", b"."):
                continue
            if part == b"..":
                if resolved:
                    resolved.pop()
                continue
            resolved.append(part)
            path = b"/".join(resolved)
            row = self.entry(path)
            if not row:
                return None
            meta, src, pos = self.db.execute("select * from inode where rowid=?", (row[0],)).fetchone()
            item = header(path, meta)
            if item.issym():
                links += 1
                if links > 40:
                    invalid("A required file has a link loop.")
                target = os.fsencode(item.linkname)
                resolved = [] if target.startswith(b"/") else resolved[:-1]
                parts = target.split(b"/") + parts
            elif not parts:
                return item, src, pos
            elif not item.isdir():
                return None

    def read(self, path, limit, prefix=False):
        row = self.lookup(path)
        if not row or not row[0].isreg():
            return None
        item, src, pos = row
        if item.size > limit and not prefix:
            invalid("A required system file exceeds the size limit.")
        with open(src, "rb") as data:
            data.seek(pos)
            return data.read(min(item.size, limit))

    def write(self, output, merged, marker, identity):
        query = "select path,ino,meta,src,start from tree join inode on ino=inode.rowid"
        if not merged:
            query += " where gen=?"
        self.db.execute("drop table if exists written")
        self.db.execute("create temp table written(ino integer primary key,path blob)")
        with tarfile.open(output, "w") as dst:
            if not merged:
                for key, in self.db.execute("select path from removals order by path"):
                    parent, _, leaf = key.rpartition(b"/")
                    replaced = self.entry(b"/".join(filter(None, (parent, leaf[4:]))))
                    if replaced and leaf != b".wh..wh..opq":
                        if replaced[1] != tarfile.DIRTYPE:
                            continue
                        key = b"/".join(filter(None, (parent, leaf[4:], b".wh..wh..opq")))
                    dst.addfile(tarfile.TarInfo(os.fsdecode(key)))
            args = () if merged else (self.gen,)
            total, = self.db.execute(f"select count(*) from ({query})", args).fetchone()
            for n, (key, ino, meta, src, pos) in enumerate(self.db.execute(query+" order by path", args)):
                tick("sort", n, total)
                item = header(key, meta)
                seen = self.db.execute("select path from written where ino=?", (ino,)).fetchone()
                if seen:
                    item.type, item.size, item.linkname = b"1", 0, os.fsdecode(seen[0])
                self.db.execute("insert or ignore into written values(?,?)", (ino, key))
                if item.isreg() and item.size:
                    with open(src, "rb") as data:
                        data.seek(pos)
                        dst.addfile(item, data)
                else:
                    dst.addfile(item)
            # The initramfs reads the identity directly from this volume.
            self.parents(os.fsencode(marker))
            add(dst, marker, identity.encode()+b"\n")


def add(tar, path, data=b"", mode=0o644, *, uid=0, gid=0, kind=b"0", target=""):
    item = tarfile.TarInfo(path)
    item.type, item.linkname = kind, target
    item.size, item.mode, item.uid, item.gid = len(data), mode, uid, gid
    tar.addfile(item, io.BytesIO(data))
