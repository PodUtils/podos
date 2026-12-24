#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Make the read-only layers of a system from complete roots (README.md).

    layers.py new  NN ID UPPER.tar OUT.tar LOWER.tar
    layers.py rest NN ID UPPER.tar OUT.tar LOWER.tar LAYER.tar...

new   the paths that UPPER has and LOWER has not: the layer of a feature
rest  what is still different between UPPER, a root that a real package
      manager made, and LOWER with the layers over it (the last one on top):
      changed files, and a whiteout for each path that UPPER has not. With this
      layer on top, the merged tree is UPPER

A whiteout is a character device 0:0, as overlayfs has it. A layer also has
the directories above its files, and /usr/lib/kw-layer/id-NN with ID and a hash of the
layer, for the initramfs. `rest` checks its own result: it merges all layers again and
compares each path. The output is the same for the same input.
Exit codes: 0 done, 1 the merged tree is not UPPER, 64 usage.
"""
import copy
from contextlib import ExitStack
import hashlib
import io
import sys
import tarfile

XATTR = "SCHILY.xattr."


def norm(name):
    return name.removeprefix("./").strip("/")


def key(e):
    """What must be equal: type, mode, owner, time, link, device, xattrs, content."""
    i, data = e[:2]
    x = tuple(sorted((k, v) for k, v in i.pax_headers.items() if k.startswith(XATTR)))
    return (i.type, i.mode, i.uid, i.gid, int(i.mtime), i.linkname, i.devmajor, i.devminor, x,
            data)


def read(path):
    """path -> (TarInfo, SHA-256 or None, file). Each name of a hard link has the
    content, and the names of one file have the same `file`: this tar and the
    first name. Times are whole seconds."""
    out = {}
    with tarfile.open(path) as t:
        for i in t:
            n = i.name = norm(i.name)
            # These would hide or move files of the layers below.
            if any(k.startswith((XATTR + "trusted.overlay.", XATTR + "user.overlay.")) for k in i.pax_headers):
                raise SystemExit(f"layers.py: {path}: {n} has an attribute of overlayfs")
            if i.islnk():
                target = out[norm(i.linkname)]
                i = copy.copy(target[0])
                i.name = n
                out[n] = (i, *target[1:])
            elif n:
                digest = None
                if i.isfile():
                    with t.extractfile(i) as content:
                        digest = hashlib.file_digest(content, "sha256").digest()
                out[n] = (i, digest, (path, n))
    return out


def whiteout(i):
    return i.ischr() and i.devmajor == 0 and i.devminor == 0


def merge(lower, layer):
    """The tree that overlayfs shows for `layer` above `lower`."""
    out = dict(lower)
    for n, e in layer.items():
        old = out.get(n)
        if whiteout(e[0]) or (old and old[0].isdir() and not e[0].isdir()):
            for x in [x for x in out if x.startswith(n + "/")]:
                del out[x]
            out.pop(n, None)
        if not whiteout(e[0]):
            out[n] = e
    return out


def groups(tree):
    """path -> all names of the same file, for each file with more than one."""
    names = {}
    for n, e in tree.items():
        if e[1] is not None:
            names.setdefault(e[2], set()).add(n)
    return {n: frozenset(g) for g in names.values() if len(g) > 1 for n in g}


def differ(want, have):
    """The paths of `want` that `have` lacks or has in another way."""
    a, b = groups(want), groups(have)
    return [n for n in want if n not in have or key(want[n]) != key(have[n]) or a.get(n) != b.get(n)]


def pick(names, tree):
    """The entries `names` of `tree`, with their parents."""
    want = set(names)
    for n in names:
        while "/" in n:
            n = n.rpartition("/")[0]
            want.add(n)
    return {n: tree[n] for n in want}


def write(path, entries, number, name, tree):
    # Without an entry for the root, mkfs.erofs gives it the owner and the mode
    # of some directory of the build host.
    if "." in tree:
        entries.setdefault(".", tree["."])
    # The name of a layer has its content in it: the initramfs refuses the
    # changes of a machine that was made with another one.
    h, links = hashlib.sha256(), groups(entries)
    for n in sorted(entries):
        h.update(repr((n, key(entries[n]), sorted(links.get(n, ())))).encode())
    name = f"{name}-{h.hexdigest()[:16]}"
    label = f"usr/lib/kw-layer/id-{number}"
    epoch = max(int(i.mtime) for i, _, _ in entries.values()) if entries else 0
    for d in ("usr", "usr/lib", "usr/lib/kw-layer"):
        if d in tree:
            entries.setdefault(d, tree[d])
        elif d not in entries:
            i = tarfile.TarInfo(d)
            i.type, i.mode, i.mtime = tarfile.DIRTYPE, 0o755, epoch
            entries[d] = (i, None, d)
    i, data = tarfile.TarInfo(label), (name + "\n").encode()
    i.mode, i.size, i.mtime = 0o644, len(data), epoch
    entries[label] = (i, hashlib.sha256(data).digest(), label)
    marker = data
    first = {}
    with ExitStack() as stack, tarfile.open(path, "w", format=tarfile.PAX_FORMAT) as t:
        sources = {}
        for n in sorted(entries):
            src, data, file = entries[n]
            i = copy.copy(src)
            i.name, i.uname, i.gname, i.mtime = n, "", "", int(i.mtime)
            i.pax_headers = {k: v for k, v in i.pax_headers.items() if k.startswith(XATTR)}
            if data is not None and file in first:
                i.type, i.linkname, i.size, i.pax_headers, data = tarfile.LNKTYPE, first[file], 0, {}, None
            elif data is not None:
                first[file] = n
            if data is None:
                t.addfile(i)
            elif n == label:
                t.addfile(i, io.BytesIO(marker))
            else:
                archive = file[0]
                if archive not in sources:
                    sources[archive] = stack.enter_context(tarfile.open(archive))
                with sources[archive].extractfile(src) as content:
                    t.addfile(i, content)


def main(argv):
    if len(argv) < 7 or argv[1] not in ("new", "rest") or (argv[1] == "new" and len(argv) != 7):
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 64
    mode, number, name, upper_p, out_p = argv[1:6]
    upper, lower = read(upper_p), read(argv[6])
    if mode == "new":
        names = [n for n in upper if n not in lower]
        entries = pick(names, upper)
        # A directory that both have stays that of LOWER: `rest` has the truth.
        for n in entries:
            if n in lower and lower[n][0].isdir():
                entries[n] = lower[n]
        write(out_p, entries, number, name, lower)
    else:
        merged = lower
        for p in argv[7:]:
            merged = merge(merged, read(p))
        own = {n for n in merged if n == "usr/lib/kw-layer" or n.startswith("usr/lib/kw-layer/")}
        names = differ(upper, merged)
        # All names of a changed file with hard links, so that they stay one file.
        files = {upper[n][2] for n in names if upper[n][1] is not None}
        names += [n for n, e in upper.items() if e[1] is not None and e[2] in files]
        entries = pick(set(names), upper)
        for n in sorted(merged):
            parent = n.rpartition("/")[0]
            # Below a path that is gone, or no directory any more, nothing shows.
            if n not in upper and n not in own and (not parent or parent in upper and upper[parent][0].isdir()):
                i = tarfile.TarInfo(n)
                i.type, i.mode = tarfile.CHRTYPE, 0
                entries[n] = (i, None, n)
                p = n.rpartition("/")[0]
                while p:
                    entries.setdefault(p, upper[p])
                    p = p.rpartition("/")[0]
        write(out_p, entries, number, name, upper)
        last = merge(merged, read(out_p))
        bad = differ(upper, last)
        bad += [n for n in last if n not in upper and n != "usr/lib/kw-layer" and not n.startswith("usr/lib/kw-layer/")]
        if bad:
            print(f"layers.py: {len(bad)} paths are not as in {upper_p}: {bad[:10]}", file=sys.stderr)
            return 1
    size = sum(i.size for i, d, _ in entries.values() if d is not None)
    gone = sum(whiteout(i) for i, _, _ in entries.values())
    print(f"layers.py: {name}: {len(entries)} entries, {size >> 20} MiB, {gone} whiteouts")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
