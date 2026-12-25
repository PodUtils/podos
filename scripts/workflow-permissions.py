#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
# A workflow that calls another one of this repository grants each permission
# that a job of the called one asks for. Else GitHub starts no job at all
# ("startup_failure"), and says nothing before that: the release workflow is one.
#
#   scripts/workflow-permissions.py [DIR]     (default: .github/workflows)
#
# It reads the form that the workflows here have: jobs at two spaces, their keys
# at four, permissions at six. Prints one line for each fault.
# Exit codes: 0 each call grants enough, 1 one does not, or a file is not read.
import pathlib
import re
import sys

RANK = {"none": 0, "read": 1, "write": 2}


def jobs(path):
    """The jobs of a workflow: {name: (called file or None, permissions or None)}, and its own permissions."""
    out, own, job, block = {}, None, None, None
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        key, _, value = line.strip().partition(":")
        value = value.split(" #")[0].strip()
        if indent == 0:
            job, block = None, "top" if key == "permissions" and not value else "jobs" if key == "jobs" else None
            own = {} if block == "top" else own
        elif block == "top" and indent == 2:
            own[key] = value
        elif block in ("jobs", "job", "perm") and indent == 2:
            job, block = key, "job"
            out[job] = [None, None]
        elif job and indent == 4:
            block = "job"
            if key == "uses" and value.startswith("./"):
                out[job][0] = value[2:]
            elif key == "permissions":
                block, out[job][1] = "perm", {}
        elif job and block == "perm" and indent == 6:
            out[job][1][key] = value
    return out, own or {}


def main():
    where = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".github/workflows")
    files = {f.name: jobs(f) for f in sorted(where.glob("*.yml"))}
    bad = calls = 0
    for name, (mine, own) in files.items():
        for job, (called, grants) in mine.items():
            if not called:
                continue
            calls += 1
            target = re.sub(r".*/", "", called)
            if target not in files:
                print(f"workflow-permissions: {name}: {job} calls {called}, which is not there", file=sys.stderr)
                bad = 1
                continue
            has = own if grants is None else grants
            theirs, default = files[target]
            for other, (_, asks) in theirs.items():
                for what, level in (default if asks is None else asks).items():
                    if RANK.get(level, 0) > RANK.get(has.get(what, "none"), 0):
                        print(f"workflow-permissions: {name}: {job} must grant `{what}: {level}`: {target}, job {other}, asks for it", file=sys.stderr)
                        bad = 1
    if not calls:
        print("workflow-permissions: no call of a workflow found: has the form changed?", file=sys.stderr)
        bad = 1
    return bad


sys.exit(main())
