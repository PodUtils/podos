#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Write packages.lock: each package of the Arch image with its dependencies.

    lock.py MIRROR PACKAGES.list KEYRING CACHE >packages.lock

With a list that joins packages.list and those of all features it writes
features.lock. Make both on the same day.

It reads the databases core, extra and alarm of the mirror, takes the closure
of the list over the dependencies, downloads each package to CACHE and checks
its SHA-256 (from the database) and its signature (with the keyring of Arch
Linux ARM). A line of the lock is: SHA-256, size, REPO/FILE. The mirror
removes a package when a new version comes, so keep CACHE with the lock.
Exit codes: 0 done, 1 a package is missing or its signature is wrong.
"""
import hashlib
import io
import os
import re
import subprocess
import sys
import tarfile
import urllib.parse
import urllib.request

mirror, wanted, keyring, cache = sys.argv[1:]


def get(path):
    with urllib.request.urlopen(f"{mirror}/{urllib.parse.quote(path)}") as r:
        return r.read()


def fields(text):
    out = {}
    for block in text.split("\n\n"):
        lines = block.strip().split("\n")
        if lines[0].startswith("%"):
            out[lines[0].strip("%")] = lines[1:]
    return out


name = lambda dep: re.split("[<>=]", dep)[0]
db, provides = {}, {}
for repo in ("core", "extra", "alarm"):
    entries = {}
    with tarfile.open(fileobj=io.BytesIO(get(f"{repo}/{repo}.db"))) as t:
        for m in t:
            if m.isfile():
                entries.setdefault(m.name.split("/")[0], []).append(t.extractfile(m).read().decode())
    for key in sorted(entries):
        p = fields("\n\n".join(entries[key]))
        n = p["NAME"][0]
        if n in db:  # The first repository wins, as in pacman.conf.
            continue
        p["REPO"] = repo
        db[n] = p
        for x in p.get("PROVIDES", []):
            provides.setdefault(name(x), []).append(n)

found = {}


def add(dep, by):
    n = name(dep)
    n = n if n in db else next(iter(provides.get(n, [])), None)
    if n is None:
        sys.exit(f"lock.py: no package for {dep} (needed by {by})")
    if n not in found:
        found[n] = db[n]
        for d in db[n].get("DEPENDS", []):
            add(d, n)


for line in open(wanted):
    if line.strip() and not line.startswith("#"):
        add(line.strip(), "the list")

os.makedirs(cache, exist_ok=True)
keys = os.path.join(cache, "archlinuxarm.keys")
subprocess.run(["gpg", "--batch", "--yes", "--dearmor", "-o", keys, keyring], check=True)
for n in sorted(found):
    p = found[n]
    file, want, path = p["FILENAME"][0], p["SHA256SUM"][0], None
    path = os.path.join(cache, file)
    if not os.path.exists(path):
        data = get(f"{p['REPO']}/{file}")
        open(path, "wb").write(data)
    if not os.path.exists(path + ".sig"):  # A build has the package alone in its cache.
        open(path + ".sig", "wb").write(get(f"{p['REPO']}/{file}.sig"))
    if hashlib.sha256(open(path, "rb").read()).hexdigest() != want:
        sys.exit(f"lock.py: {file} has not the SHA-256 of the database")
    r = subprocess.run(["gpgv", "--keyring", os.path.abspath(keys), path + ".sig", path], capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"lock.py: {file}: the signature is wrong\n{r.stderr}")
    print(want, p["CSIZE"][0], f"{p['REPO']}/{file}")
print(f"lock.py: {len(found)} packages", file=sys.stderr)
