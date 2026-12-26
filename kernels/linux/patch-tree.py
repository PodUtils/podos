#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Work on the kernel patches of a target as commits.

  patch-tree.py make TARGET TARBALL DIR
      DIR becomes a git repository with the files that the series of TARGET touches, and one
      commit for each patch. A patch without its exact context stops it (exit code 1).
      TARBALL is the source of the target, for example linux-7.4.tar.xz.
  patch-tree.py patch DIR MESSAGE OUT.patch [FILE ...]
      What has changed in DIR since the last commit (in these FILEs, or in all) becomes a
      patch with the text of the file MESSAGE, and a commit. The first line of MESSAGE is
      the subject. Then add the patch to PATCHES in targets/TARGET.env.
  patch-tree.py recount FILE ...
      Set the line counts of each hunk header right, for a diff that was written by hand
      or by a model.

It needs git, patch and tar. Exit codes: 0 done, 1 a patch does not apply, 64 usage."""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
WHO = ["-c", "user.name=podos", "-c", "user.email=podos@localhost", "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false"]


def git(tree, *args):
    return subprocess.run(["git", "-C", tree, *WHO, *args], check=True, stdout=subprocess.PIPE).stdout


def series(target):
    with open(os.path.join(HERE, "targets", target + ".env"), encoding="utf-8") as f:
        return [os.path.join(HERE, "patches", p) for p in re.search(r'(?ms)^PATCHES="(.*?)"$', f.read()).group(1).split()]


def make(target, tarball, tree):
    patches, files = series(target), set()
    for p in patches:
        with open(p, encoding="utf-8", errors="replace") as f:
            files |= set(re.findall(r"(?m)^--- a/([^\t\n]+)", f.read()))
    os.makedirs(tree)
    names = subprocess.run(["tar", "tf", tarball], check=True, stdout=subprocess.PIPE, text=True).stdout.split("\n")
    top = names[0].split("/")[0]
    want = [n for n in names if n[len(top) + 1:] in files]
    subprocess.run(["tar", "xf", tarball, "-C", tree, "--strip-components=1", "-T", "-"], input="\n".join(want), check=True, text=True)
    git(tree, "init", "-q")
    git(tree, "add", "-A")
    git(tree, "commit", "-qm", "the source of " + target)
    for p in patches:
        r = subprocess.run(["patch", "-p1", "-F0", "-s", "--no-backup-if-mismatch", "-i", p], cwd=tree)
        if r.returncode:
            print(f"patch-tree: {os.path.relpath(p, HERE)} does not apply with its exact context", file=sys.stderr)
            return 1
        git(tree, "add", "-A")
        git(tree, "commit", "-q", "--allow-empty", "-m", os.path.basename(p))
    print(f"patch-tree: {len(want)} files, {len(patches)} patches in {tree}")
    return 0


def patch(tree, message, out, *files):
    git(tree, "add", "-A", "--", *(files or ["."]))
    diff = git(tree, "diff", "--cached").decode()
    if not diff:
        print("patch-tree: nothing has changed", file=sys.stderr)
        return 1
    with open(message, encoding="utf-8") as f:
        text = f.read().strip("\n")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(f"Subject: [PATCH] {text}\n\n---\n{git(tree, 'diff', '--cached', '--stat').decode()}\n{diff}")
    git(tree, "commit", "-qm", os.path.basename(out))
    return 0


def recount(*names):
    for name in names:
        with open(name, encoding="utf-8", newline="") as f:
            lines = f.read().replace("\r\n", "\n").split("\n")
        done, i = [], 0
        while i < len(lines):
            m = re.match(r"@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@(.*)", lines[i])
            i += 1
            if not m:
                done.append(lines[i - 1])
                continue
            body = []
            while i < len(lines) and not re.match(r"@@ |diff --git ", lines[i]) and not (lines[i].startswith("--- ") and lines[i + 1].startswith("+++ ")):
                if not lines[i] and i == len(lines) - 1:
                    break
                body.append(lines[i] or " ")
                i += 1
            old, new = (sum(x[0] in c for x in body) for c in (" -", " +"))
            done += [f"@@ -{m[1]},{old} +{m[2]},{new} @@{m[3]}", *body]
        with open(name, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(done))
    return 0


def main(argv):
    least = {"make": (make, 3, 3), "patch": (patch, 3, 99), "recount": (recount, 1, 99)}
    if len(argv) < 2 or argv[1] not in least or not least[argv[1]][1] <= len(argv) - 2 <= least[argv[1]][2]:
        print(__doc__, file=sys.stderr)
        return 64
    return least[argv[1]][0](*argv[2:])


if __name__ == "__main__":
    sys.exit(main(sys.argv))
