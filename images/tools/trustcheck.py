#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Check the trust line of a podos image root (docs/design.md, Layers).

    trustcheck.py ROOT.tar host|agent-box|web

Every image: no SSH host key, no machine id, no authorized_keys, no
private SSH key of a user, no tailnet state. agent-box also: no AGENTS.md,
no sudoers rule of the operator user `pod`, no podssh or podnode binary,
no fleet configuration of podinit or podnode, no credential file of a
tool (cargo, git, gh, docker, npm). agent-box and web: no regular file outside /usr/share/doc and the test data of packages
that holds a PEM private key.

Prints one line per fault. Exit codes: 0 the root keeps the line, 1 a
fault, 64 usage.
"""
import fnmatch
import re
import sys
import tarfile

EVERY = [
    "etc/ssh/ssh_host_*",
    "home/*/.ssh/authorized_keys",
    "root/.ssh/authorized_keys",
    "home/*/.ssh/id_*",
    "root/.ssh/id_*",
    "var/lib/tailscale/*",
]
AGENT_BOX = [
    "home/*/AGENTS.md",
    "root/AGENTS.md",
    "etc/sudoers.d/pod*",
    "usr/local/bin/podssh",
    "usr/local/bin/podnode",
    "etc/podinit*",
    "etc/podnode*",
    "*/.cargo/credentials*",
    "*/.git-credentials",
    "*/.config/gh/hosts.yml",
    "*/.docker/config.json",
    "*/.npmrc",
]
# A key, not the marker alone (programs hold the marker as a format string):
# BEGIN, at least one line of base64, END.
PEM = re.compile(rb"-----BEGIN ((?:RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY)-----\r?\n"
                 rb"(?:[A-Za-z0-9+/=:, -]*\r?\n)*[A-Za-z0-9+/=]{40,}\r?\n"
                 rb"(?:[A-Za-z0-9+/=]*\r?\n)*-----END \1-----")
# Package test data and documentation hold sample keys by design.
PEM_ALLOWED = ["usr/share/doc/*", "usr/lib/python3*/test/*", "usr/share/*/test*/*", "usr/local/lib/rustlib/*"]


def main(argv):
    if len(argv) != 3 or argv[2] not in ("host", "agent-box", "web"):
        print("usage: trustcheck.py ROOT.tar host|agent-box|web", file=sys.stderr)
        return 64
    rules = EVERY + (AGENT_BOX if argv[2] == "agent-box" else [])
    faults = []
    with tarfile.open(argv[1], "r:*") as t:
        for ti in t:
            n = ti.name[2:] if ti.name.startswith("./") else ti.name
            for r in rules:
                if fnmatch.fnmatchcase(n, r):
                    faults.append(f"{n}: matches {r}")
            if n == "etc/machine-id" and ti.isfile() and ti.size > 1:
                faults.append(f"{n}: holds a machine id")
            if argv[2] != "host" and ti.isfile() and ti.size < 1 << 20:
                if any(fnmatch.fnmatchcase(n, a) for a in PEM_ALLOWED):
                    continue
                data = t.extractfile(ti).read()
                if PEM.search(data):
                    faults.append(f"{n}: holds a PEM private key")
    for f in faults:
        print(f"trustcheck: {argv[2]}: {f}")
    if not faults:
        print(f"trustcheck: {argv[2]}: {argv[1]}: the trust line holds")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
