#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Check the list of the inputs of the static links of QEMU (linked.txt).

    linked.py PIN_ENV LINKED_TXT SOURCE_DIR

Each line of LINKED_TXT: FILE<TAB>OWNER<TAB>VERSION<TAB>LICENCE<TAB>SOURCE
(hypervisors/qemu/container.sh writes it). OWNER is the package
(PKG_NAME of PIN_ENV), dep:NAME (a DEP_NAME_* of PIN_ENV) or apk:NAME (a
package of Alpine). A file with a copyleft licence must name a source
asset that is in SOURCE_DIR, unless its owner is in LINK_EXCEPTIONS.
Ported from scripts/pkg.py of PodUtils/static-pkgs (0BSD).
Exit codes: 0 the list passes, 1 a fault, 64 usage.
"""

import os
import re
import sys

COPYLEFT = re.compile(r"(^|[^A-Za-z])(A?GPL|LGPL|MPL|EPL|EUPL|CDDL|OSL|CC-BY-SA)", re.IGNORECASE)


def copyleft(licence):
    """True when the licence asks for the source. An expression with OR is
    free of it when one alternative is; parentheses or no licence count as
    copyleft."""
    licence = licence.strip()
    if not licence or licence in ("-", "unknown") or "(" in licence:
        return not licence or licence in ("-", "unknown") or bool(COPYLEFT.search(licence))
    return all(COPYLEFT.search(alt) for alt in re.split(r"\s+OR\s+", licence))


def pins(path):
    env = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, v = line.split("=", 1)
                env[k] = v
    return env


def main(argv):
    if len(argv) != 4:
        print("usage: linked.py PIN_ENV LINKED_TXT SOURCE_DIR", file=sys.stderr)
        return 64
    env, listing, srcdir = pins(argv[1]), argv[2], argv[3]
    # A variant (build.sh) passes its PKG_NAME in the environment.
    env["PKG_NAME"] = os.environ.get("PKG_NAME") or env["PKG_NAME"]
    name, licence_pkg = env["PKG_NAME"], env["PKG_LICENCE"]
    deps = {}
    for k, v in env.items():
        m = re.fullmatch(r"DEP_([A-Z0-9]+)_LICENCE", k)
        if m:
            deps[m.group(1).lower()] = (v, env.get(f"DEP_{m.group(1)}_ASSET", ""))
    declared = {f"qemu-{env['PKG_VERSION']}.tar.xz", f"qemu-{env['PKG_VERSION']}-subprojects.tar.xz"}
    declared |= {asset for _, asset in deps.values()}
    exceptions = set(filter(None, env.get("LINK_EXCEPTIONS", "").split(",")))
    faults, rows = [], 0
    try:
        lines = open(listing, encoding="utf-8").read().splitlines()
    except (OSError, UnicodeDecodeError) as e:
        print(f"linked: {listing}: {e}", file=sys.stderr)
        return 1
    for n, line in enumerate(lines, 1):
        if not line or line.startswith("#"):
            continue
        rows += 1
        cols = line.split("\t")
        if len(cols) != 5:
            faults.append(f"{listing}:{n}: not 5 fields")
            continue
        file, owner, _, licence, source = cols
        if owner == name:
            licence = licence_pkg
        elif owner.startswith("dep:") and owner[4:] in deps:
            licence = deps[owner[4:]][0]
        elif not owner.startswith("apk:"):
            faults.append(f"{listing}:{n}: {file}: no known owner ({owner})")
            continue
        if source != "-" and (source not in declared or not os.path.isfile(os.path.join(srcdir, source))):
            faults.append(f"{listing}:{n}: {file}: the source {source} is not a source asset in {srcdir}")
        elif source == "-" and copyleft(licence) and owner not in exceptions:
            faults.append(f"{listing}:{n}: {file} ({owner}, {licence}) is copyleft and has no source asset")
    if rows == 0:
        faults.append(f"{listing}: no input of the link")
    for f in faults:
        print(f"linked: {f}", file=sys.stderr)
    if not faults:
        print(f"linked: {rows} inputs of the link pass ({listing})")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
