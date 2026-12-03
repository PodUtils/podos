#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Print the input files of one static link, from the map of GNU ld.

  python3 -I hypervisors/qemu/link-inputs.py MAPFILE BASE

MAPFILE is the map that GNU ld writes for the link (-Wl,-Map=DIR/ gives
DIR/OUTPUT.map). BASE is the directory of the link: a relative name of the
map is relative to it. The output: each file of a LOAD line, as a real
path, sorted, one in each line. An archive counts when ld loads it, also
when it takes no member from it. A temporary object of LTO
(/tmp/ccXXXXXX.ltrans0.ltrans.o) that is gone comes from the other LOAD
files, and does not count. hypervisors/qemu/container.sh runs it in its
container as /recipe/link-inputs.py, and gives each file its owner.

Exit 1 when a LOAD line names no file or the map has no LOAD line, 2 for a
usage error.
"""

import os
import re
import sys

if len(sys.argv) != 3:
    print("usage: link-inputs.py MAPFILE BASE", file=sys.stderr)
    sys.exit(2)
mapfile, base = sys.argv[1], sys.argv[2]
files = set()
for line in open(mapfile, encoding="utf-8", errors="replace"):
    if not line.startswith("LOAD "):
        continue
    name = line[5:].strip()
    # A temporary object of LTO at the link (ccXXXXXX.ltrans0.ltrans.o,
    # ccXXXXXX.debug.temp.o): it comes from the other LOAD files.
    if name == "linker stubs" or (re.fullmatch(r"/tmp/cc\w+\.[\w.]+\.o", name) and not os.path.exists(name)):
        continue
    path = os.path.realpath(os.path.join(base, name))
    if not os.path.isfile(path):
        sys.exit(f"linked: {mapfile}: LOAD {name} names no file")
    files.add(path)
if not files:
    sys.exit(f"linked: {mapfile} has no LOAD line")
print("\n".join(sorted(files)))
