#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Random trees for layers.py: a base, two features and a selection. `rest`
itself compares the merged tree with the reference and ends with 1 if one path
differs; this also makes sure that it can see a fault. And the faults that
release-assets.py must see.

    layers_test.py [ROUNDS]
"""
import contextlib
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import random
import shutil
import sys
import tarfile
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import layers  # noqa: E402


def entry(r, kind, link=""):
    i = tarfile.TarInfo("x")
    i.mode, i.uid, i.mtime = r.choice((0o755, 0o644, 0o4755)), r.choice((0, 1000)), r.randrange(3)
    if kind == "dir":
        i.type = tarfile.DIRTYPE
        return i, None
    if kind == "sym":
        i.type, i.linkname = tarfile.SYMTYPE, r.choice(("a", "../b"))
        return i, None
    if kind == "hard":
        i.type, i.linkname = tarfile.LNKTYPE, link
        return i, None
    data = bytes([r.randrange(4)]) * r.randrange(1, 4)
    i.size = len(data)
    if r.random() < 0.2:
        i.pax_headers = {"SCHILY.xattr.user.k": r.choice("12")}
    return i, data


def change(r, tree, steps):
    tree = dict(tree)
    # Each system has these two: a layer puts its id there.
    for n in ("usr", "usr/lib"):
        tree.setdefault(n, entry(r, "dir"))
    for _ in range(steps):
        dirs = [""] + [n for n, (i, _) in tree.items() if i.isdir()]
        name = (r.choice(dirs) + "/" + r.choice("abcdef")).strip("/")
        files = sorted(n for n, (i, d) in tree.items() if d is not None and not (n + "/").startswith(name + "/"))
        targets = {i.linkname for i, _ in tree.values() if i.islnk()}
        gone = [n for n in tree if (n + "/").startswith(name + "/")]
        if any(n in targets for n in gone):
            continue  # The file of a hard link stays, as in a tar.
        kind = r.choice(("file", "file", "dir", "sym", "hard", "gone"))
        if kind == "hard" and not files:
            continue
        if not (kind == "dir" and name in tree and tree[name][0].isdir()):
            for n in gone:
                del tree[n]
        if kind != "gone":
            tree[name] = entry(r, kind, r.choice(files) if kind == "hard" else "")
    return tree


def save(path, tree):
    # A hard link comes after its file.
    with tarfile.open(path, "w", format=tarfile.PAX_FORMAT) as t:
        for n in sorted(tree, key=lambda n: (tree[n][0].islnk(), n)):
            i, d = tree[n]
            j = tarfile.TarInfo(n)
            for a in ("type", "mode", "uid", "mtime", "linkname", "size", "pax_headers"):
                setattr(j, a, getattr(i, a))
            t.addfile(j, io.BytesIO(d) if d is not None else None)


def run(*a):
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        return layers.main(["layers.py", *a])


def assets_test():
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location("release_assets", os.path.join(here, "release-assets.py"))
    tool = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tool)
    base = hashlib.sha256(b"root").hexdigest()

    def result(change):
        with tempfile.TemporaryDirectory() as d:
            source, assets = Path(d, "dl/image-debian-features-arm64"), Path(d, "assets")
            source.mkdir(parents=True)
            assets.mkdir()
            names = ("debian-code", "debian-code.select")
            for n in names:
                (source / f"{n}.erofs").write_bytes(n.encode())
            (source / "SHA256SUMS").write_text("of the job")
            (source / "web-arm64.kwroot.erofs").write_bytes(b"image")
            (source / "web-arm64.kwroot.json").write_text(json.dumps({"root": {"id": f"debian-13-{base[:16]}"}}))
            for p in source.glob("web-*"):
                shutil.copyfile(p, assets / p.name)
            (source / "debian-code.json").write_text(json.dumps({"base": base, "layers": [
                {"name": n, "sha256": hashlib.sha256(n.encode()).hexdigest()} for n in names]}))
            change(source, assets)
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                rc = tool.main(["release-assets.py", str(source.parent), str(assets)])
            return rc, len(list(assets.iterdir()))

    assert result(lambda s, a: None) == (0, 5)
    for what, change in (
            ("another image in the release", lambda s, a: (a / "web-arm64.kwroot.erofs").write_bytes(b"other")),
            ("no image in the release", lambda s, a: [p.unlink() for p in a.iterdir()]),
            ("a layer of another name", lambda s, a: (s / "debian-code.erofs").rename(s / "code.erofs")),
            ("another layer", lambda s, a: (s / "debian-code.erofs").write_bytes(b"other")),
            ("a layer of another system", lambda s, a: (a / "debian-code.erofs").write_bytes(b"other")),
            ("another root", lambda s, a: (s / "web-arm64.kwroot.json").write_text('{"root": {"id": "debian-13-0"}}')),
            ("no selection", lambda s, a: (s / "debian-code.json").unlink())):
        rc, count = result(change)
        assert rc == 1 and count <= 3, what


def main():
    rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    with tempfile.TemporaryDirectory() as d:
        p = lambda n: os.path.join(d, n + ".tar")
        for seed in range(rounds):
            r = random.Random(seed)
            base = change(r, {}, 12)
            a, b = change(r, base, 6), change(r, base, 6)
            both = change(r, a, 6)
            for n, tree in (("base", base), ("a", a), ("b", b), ("both", both)):
                save(p(n), tree)
            assert run("new", "10", "a", p("a"), p("la"), p("base")) == 0
            assert run("new", "20", "b", p("b"), p("lb"), p("base")) == 0
            assert run("rest", "99", "s", p("both"), p("ls"), p("base"), p("la"), p("lb")) == 0, f"seed {seed}"
            assert run("rest", "99", "s", p("base"), p("ls"), p("base"), p("la"), p("lb")) == 0, f"seed {seed}: back to the base"
    # A reference that the merge cannot reach must end red.
    layers.pick = lambda names, tree: {}
    with tempfile.TemporaryDirectory() as d:
        p = lambda n: os.path.join(d, n + ".tar")
        r = random.Random(1)
        save(p("base"), change(r, {}, 12))
        save(p("a"), change(r, change(r, {}, 12), 9))
        assert run("rest", "99", "s", p("a"), p("ls"), p("base")) == 1
    assets_test()
    print(f"layers_test: {rounds} rounds, all good")


main()
