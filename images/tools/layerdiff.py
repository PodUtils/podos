#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write the OCI layer that turns one root tar into another.

    layerdiff.py LOWER.tar UPPER.tar OUT.tar EPOCH

LOWER is the root below the layer ("-" for none: the layer is all of
UPPER). OUT holds each entry of UPPER that LOWER lacks or holds with other
content, type, mode, owner, link or extended attributes, the parent
directories of those entries, and an OCI whiteout (.wh.NAME) for each path
of LOWER that UPPER lacks (only the highest one of a removed tree). OUT is
deterministic: sorted names, owner names empty, mtime at most EPOCH, PAX.

Exit codes: 0 done, 1 an input is not a tar, 64 usage.
"""
import hashlib
import io
import sys
import tarfile


def norm(name):
    name = name[2:] if name.startswith("./") else name
    return name.rstrip("/")


def key(ti, data):
    xattrs = tuple(sorted((k, v) for k, v in ti.pax_headers.items() if k.startswith("SCHILY.xattr.")))
    digest = hashlib.sha256(data).hexdigest() if data is not None else ""
    return (ti.type, ti.mode, ti.uid, ti.gid, ti.linkname, ti.size if ti.isfile() else 0,
            ti.devmajor, ti.devminor, xattrs, digest)


def read(path):
    """name -> (TarInfo, data or None, key), in the order of the tar."""
    out = {}
    if path == "-":
        return out
    with tarfile.open(path, "r:*") as t:
        for ti in t:
            n = norm(ti.name)
            if n in ("", "."):
                continue
            data = t.extractfile(ti).read() if ti.isfile() else None
            out[n] = (ti, data, key(ti, data))
    return out


def main(argv):
    if len(argv) != 5:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 64
    lower_p, upper_p, out_p, epoch = argv[1], argv[2], argv[3], int(argv[4])
    try:
        lower, upper = read(lower_p), read(upper_p)
    except (tarfile.TarError, OSError) as e:
        print(f"layerdiff: {e}", file=sys.stderr)
        return 1

    keep = {n for n, (_, _, k) in upper.items() if n not in lower or lower[n][2] != k}
    # A hard link needs its target in the same layer.
    for n in list(keep):
        ti = upper[n][0]
        if ti.islnk():
            keep.add(norm(ti.linkname))
    # The parent directories of each kept entry.
    for n in list(keep):
        p = n.rpartition("/")[0]
        while p:
            if p in upper:
                keep.add(p)
            p = p.rpartition("/")[0]
    gone = sorted(n for n in lower if n not in upper)
    gone_set = set(gone)
    whiteouts = []
    for n in gone:
        parent = n.rpartition("/")[0]
        if parent and parent in gone_set:
            continue
        whiteouts.append((parent + "/" if parent else "") + ".wh." + n.rpartition("/")[2])

    with tarfile.open(out_p, "w", format=tarfile.PAX_FORMAT) as out:
        for n in sorted(keep | set(whiteouts)):
            if n in keep:
                src, data, _ = upper[n]
                ti = tarfile.TarInfo(n + ("/" if src.isdir() else ""))
                for a in ("type", "mode", "uid", "gid", "linkname", "devmajor", "devminor"):
                    setattr(ti, a, getattr(src, a))
                if src.islnk():
                    ti.linkname = norm(src.linkname)
                ti.size = len(data) if data is not None else 0
                ti.pax_headers = {k: v for k, v in src.pax_headers.items() if k.startswith("SCHILY.xattr.")}
            else:
                ti, data = tarfile.TarInfo(n), b""
                ti.mode = 0o644
            ti.mtime = min(int(upper[n][0].mtime), epoch) if n in upper else epoch
            ti.uname = ti.gname = ""
            out.addfile(ti, io.BytesIO(data) if data is not None else None)
    print(f"layerdiff: {out_p}: {len(keep)} entries, {len(whiteouts)} whiteouts")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
