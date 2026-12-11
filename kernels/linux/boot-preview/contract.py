#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Validate the T-085 metadata overlay (not release provenance or base-manifest validation)."""

import json
from pathlib import Path
import sys

# Kbuild arch, proposed levels in addition to unknown, and supported modes, default first.
UML = ("uml-ptrace", "uml-seccomp")
POLICY = {
    "uml": ("um", ("x86-64-v1",), UML[:1]),
    "uml-smp": ("um", ("x86-64-v1",), UML),
    "uml-smp-bbr3": ("um", ("x86-64-v1",), UML),
    "native-x86_64": ("x86", ("x86-64-v1",), ("host", "kvm-guest", "tcg-guest")),
    "native-arm64": ("arm64", ("armv8-a",), ("host", "kvm-guest", "tcg-guest")),
    "pvm-host": ("x86", ("x86-64-v1",), ("host",)),
    "pvm-guest": ("x86", ("x86-64-v1",), ("pvm-guest", "kvm-guest", "tcg-guest")),
    **{
        f"tcg-{t}": (a, ("armv8-a",) if t == "arm64" else (), ("tcg-guest",))
        for t, a in (
            ("arm64", "arm64"),
            ("loongarch64", "loongarch"),
            ("ppc64le", "powerpc"),
            ("riscv64", "riscv"),
            ("s390x", "s390"),
        )
    },
}


def need(ok, message):
    if not ok:
        raise ValueError(message)


def unique(pairs):
    value = dict(pairs)
    need(len(value) == len(pairs), "duplicate JSON field")
    return value


def validate(doc):
    need(
        isinstance(doc, dict)
        and doc.get("schema") == "podos-artifact-1"
        and "kind" not in doc
        and "version" not in doc
        and isinstance(doc.get("target"), str)
        and doc["target"] in POLICY,
        "not a supported bootable Linux kernel manifest",
    )
    arch, levels, allowed = POLICY[doc["target"]]
    files = doc.get("files")
    need(
        doc.get("arch") == arch
        and type(files) is list
        and all(isinstance(f, dict) for f in files)
        and sum(f.get("role") == "kernel" for f in files) == 1,
        "wrong architecture or kernel role",
    )
    maximum = doc.get("vcpus_max")
    need(type(maximum) is int and maximum > 0, "invalid CPU maximum")
    req = doc.get("boot_requirements")
    per = {"mode", "isolation_grade", "ncpus_verified"}
    need(
        isinstance(req, dict) and set(req) == per | {"cpu_isa_level", "static_release_compliant", "modes"},
        "wrong boot_requirements fields",
    )
    need(
        req["cpu_isa_level"] in ("unknown", *levels)
        and req["mode"] == allowed[0]
        and type(req["static_release_compliant"]) is bool,
        "invalid ISA, default mode or static status",
    )
    rows = req["modes"]
    seen = set()
    default = None
    need(type(rows) is list and 0 < len(rows) <= len(allowed), "invalid mode list")
    for row in rows:
        need(isinstance(row, dict) and set(row) == per, "wrong per-mode fields")
        mode = row["mode"]
        grade = row["isolation_grade"]
        counts = row["ncpus_verified"]
        need(mode in allowed and mode not in seen, "unknown or duplicate mode")
        seen.add(mode)
        need(
            grade in ("trusted", "untrusted", "none") and ((mode == "host") == (grade == "none")),
            "invalid isolation grade",
        )
        need(mode not in (*UML, "pvm-guest") or grade == "trusted", "unproved isolated workload grade")
        need(
            type(counts) is list
            and all(type(n) is int and 1 <= n <= maximum for n in counts)
            and counts == sorted(set(counts)),
            "invalid verified counts",
        )
        if mode == req["mode"]:
            default = row
    need(
        default is not None
        and req["isolation_grade"] == default["isolation_grade"]
        and type(req["ncpus_verified"]) is list
        and all(type(n) is int for n in req["ncpus_verified"])
        and req["ncpus_verified"] == default["ncpus_verified"],
        "inconsistent default row",
    )
    return req


if __name__ == "__main__":
    try:
        if len(sys.argv) != 2:
            sys.exit("usage: contract.py PREVIEW.json")
        doc = json.loads(Path(sys.argv[1]).read_bytes(), object_pairs_hook=unique)
        validate(doc)
        print(doc["target"] + ": boot requirements shape valid (not a host-fit check)")
    except (OSError, ValueError, TypeError, KeyError) as e:
        sys.exit(f"contract: {e}")
