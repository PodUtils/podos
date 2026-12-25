#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Print each file and each commit that the builds of podos download, from the
pin files themselves: one line "SET KEY KIND LICENCE PATH URL [REF]".

    scripts/pins.py [SET...]          the lines of these sets (default: all)
    scripts/pins.py --id SET          the id of the content of a set
    scripts/pins.py --sets            the names of the sets
    scripts/pins.py --self-test       the table test of the reader

KEY is the SHA-256 of a file, or the commit of a git source. KIND is `file` or
`git`; `source` and `source-git` (source code for a licence, which no build
takes); `own` (a release of a PodUtils repository: no third party can delete it,
so podos keeps no copy). LICENCE comes from licences.list, which a person writes
after a look at the licence: a pin with no line there is a fault. REF is a tag.
A key is in the first set that has it.

A pin file has lines NAME=VALUE. These names belong together:
    P_URL, P_SHA256            also with one ending for both: P_URL_amd64
    P_TARBALL, P_TARBALL_SHA256 and P_SIGNATURE, P_SIGNATURE_SHA256
    P_REPO, P_COMMIT, and P_TAG or P_REF
A lock file has lines "SHA256 URL".
Exit codes: 0 done, 1 a pin is wrong or has no licence, 64 usage.
"""
import fnmatch
import glob
import hashlib
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# The order matters: a key that two sets name belongs to the first one.
SETS = {
    "tools": ["kernels/toolchain.env"],
    "kernels": ["kernels/linux/targets/*.env", "kernels/lkl/pin.env", "kernels/linux/boot/qemu.env", "kernels/linux/boot/gvisor.env"],
    "unkernel": ["kernels/unkernel/sources.list"],
    "hypervisors": ["hypervisors/*/pin.env"],
    "images": ["images/pin.env", "images/systems/*/system.env", "images/systems/ubuntu/firefox.deb.lock"],
    "checks": ["images/web/system/checks/x86/packages.lock", "images/web/system/checks/x86/appimages.lock"],
    "vm": ["vm/image/pin.env", "vm/passt/pin.env"],
}
OWN = re.compile(r"https://github\.com/PodUtils/[^/]+/releases/download/")
SUM, COMMIT = re.compile(r"[0-9a-f]{64}"), re.compile(r"[0-9a-f]{40}")


class Fault(Exception):
    pass


def variables(text):
    """The NAME=VALUE lines of a pin file. A value can use an earlier name ($NAME)."""
    out = {}
    for m in re.finditer(r'^([A-Za-z_]\w*)=("([^"\n]*)"|[^\s"]*)[ \t]*$', text, re.M):
        value = m[3] if m[3] is not None else m[2]
        out[m[1]] = re.sub(r"\$\{?(\w+)\}?", lambda v: out.get(v[1], v[0]), value)
    return out


def from_env(name, text):
    v = variables(text)
    for key, url in v.items():
        m = re.fullmatch(r"(\w+?_(?:URL|TARBALL|SIGNATURE))(_[A-Za-z0-9]+)?", key)
        if m and url.startswith(("http://", "https://")):
            base, end = m[1], m[2] or ""
            sums = [base[:-4] + "_SHA256" + end] if base.endswith("_URL") else [base + "_SHA256" + end]
            if key == "SRC_URL" and v.get("SRC_KIND") == "git":
                yield v.get("SRC_COMMIT", ""), "git", v.get("SRC_NAME", "src"), url, ""
            else:
                yield v.get(sums[0], ""), "file", os.path.basename(url.split("?")[0]), url, ""
        elif key.endswith("_REPO") and url.startswith("https://"):
            p = key[:-5]
            tag = v.get(p + "_TAG") or v.get(p + "_REF")
            if p == "LLVM":
                tag = "llvmorg-" + v["LLVM_VERSION"]
            yield v.get(p + "_COMMIT", ""), "git", os.path.basename(url).removesuffix(".git") or p.lower(), url, "refs/tags/" + tag if tag else ""


def from_lock(name, text):
    for line in text.splitlines():
        if line and not line.startswith("#"):
            key, url = line.split()
            yield key, "file", os.path.basename(url), url, ""


def licences(text):
    return [line.split() for line in text.splitlines() if line and not line.startswith("#")]


def licence(url, table):
    for pattern, words in table:
        if fnmatch.fnmatchcase(url, pattern):
            return words
    raise Fault(f"licences.list has no line for {url}: read its licence and add one")


def pins(read, names, table):
    """All lines, from read(path) and names(pattern)."""
    seen = {}
    for group, patterns in SETS.items():
        for path in [p for x in patterns for p in names(x)]:
            text = read(path)
            if path.endswith("sources.list"):
                rows = []
                for line in text.splitlines():
                    if line and not line.startswith("#"):
                        key, kind, words, place, url, *ref = line.split()
                        rows.append((key, kind, place, url, ref[0] if ref else "", words))
            else:
                rows = [(*r, None) for r in (from_env if path.endswith(".env") else from_lock)(path, text)]
            for key, kind, place, url, ref, words in rows:
                want = COMMIT if kind.endswith("git") else SUM
                if not want.fullmatch(key):
                    raise Fault(f"{path}: {url} has no pinned {'commit' if want is COMMIT else 'SHA-256'}")
                if OWN.match(url):
                    kind, words = "own", "-"
                if key in seen:
                    continue
                seen[key] = (group, key, kind, words or licence(url, table), place, url, ref)
    return list(seen.values())


def identity(rows):
    """The id of a set: it changes when a file or a commit of the set changes, and only then."""
    return hashlib.sha256("\n".join(sorted(r[1] for r in rows if r[2] != "own" and r[3] != "NO-COPY")).encode()).hexdigest()[:10]


def load():
    def read(p):
        with open(os.path.join(ROOT, p), encoding="utf-8") as f:
            return f.read()
    return pins(read, lambda x: sorted(os.path.relpath(p, ROOT).replace(os.sep, "/") for p in glob.glob(os.path.join(ROOT, x))),
                licences(read("scripts/licences.list")))


def self_test():
    a, b, c = "a" * 64, "b" * 64, "c" * 40
    table = [["https://x/*", "MIT"]]
    def run(files):
        names = lambda x: sorted(p for p in files if fnmatch.fnmatchcase(p, x))
        try:
            return [(r[0], r[1][:1], r[2], r[4], r[6]) for r in pins(files.__getitem__, names, table)]
        except Fault as e:
            return str(e).split(":")[0]
    env = "kernels/toolchain.env"
    cases = [
        ("a file", {env: f"A_URL=https://x/f\nA_SHA256={a}\n"}, [("tools", "a", "file", "f", "")]),
        ("a file for each architecture", {env: f"A_URL_amd64=https://x/f\nA_SHA256_amd64={a}\nA_URL_arm64=https://x/g\nA_SHA256_arm64={b}\n"},
         [("tools", "a", "file", "f", ""), ("tools", "b", "file", "g", "")]),
        ("a value with an earlier name", {env: f"P=https://x\nA_URL=$P/f\nA_SHA256={a}\n"}, [("tools", "a", "file", "f", "")]),
        ("a commit with its tag", {env: f"A_REPO=https://x/r.git\nA_TAG=v1\nA_COMMIT={c}\n"}, [("tools", "c", "git", "r", "refs/tags/v1")]),
        ("a tarball and its signature", {env: f"A_TARBALL=https://x/t\nA_TARBALL_SHA256={a}\nA_SIGNATURE=https://x/s\nA_SIGNATURE_SHA256={b}\n"},
         [("tools", "a", "file", "t", ""), ("tools", "b", "file", "s", "")]),
        ("a file of PodUtils", {env: f"A_URL=https://github.com/PodUtils/p/releases/download/t/f\nA_SHA256={a}\n"}, [("tools", "a", "own", "f", "")]),
        ("a key of two sets", {env: f"A_URL=https://x/f\nA_SHA256={a}\n", "vm/image/pin.env": f"A_URL=https://x/f\nA_SHA256={a}\n"},
         [("tools", "a", "file", "f", "")]),
        ("a lock file", {"images/web/system/checks/x86/packages.lock": f"{a} https://x/f\n"}, [("checks", "a", "file", "f", "")]),
        ("a URL with no checksum", {env: "A_URL=https://x/f\n"}, env),
        ("a commit that is a branch", {env: "A_REPO=https://x/r\nA_COMMIT=main\n"}, env),
        ("a URL with no licence", {env: f"A_URL=https://y/f\nA_SHA256={a}\n"}, "licences.list has no line for https"),
    ]
    bad = 0
    for name, files, want in cases:
        got = run(files)
        bad += got != want
        print(f"pins-test: {name}: {'pass' if got == want else f'fail: {got}'}")
    return bool(bad)


def main(argv):
    if argv == ["--self-test"]:
        return self_test()
    try:
        if argv == ["--sets"]:
            print(*SETS)
            return 0
        rows = load()
        if len(argv) == 2 and argv[0] == "--id" and argv[1] in SETS:
            print(identity([r for r in rows if r[0] == argv[1]]))
            return 0
        if any(a not in SETS for a in argv):
            print(f"usage: pins.py [{'|'.join(SETS)}...] | --id SET | --self-test", file=sys.stderr)
            return 64
        for r in rows:
            if not argv or r[0] in argv:
                print(*(x for x in r if x))
    except (Fault, OSError) as e:
        print(f"pins.py: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
