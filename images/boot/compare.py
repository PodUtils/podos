#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Compare the verify lines of one image on several rungs.

    compare.py RUNG.json...

The "userland" object must be the same on each rung, and no rung may show
a systemd ordering cycle. On each machine rung (not container) the kernel
must show the tuning of podos (zswap on with zstd, bbr, fq), no unit or
mount may have failed, and /dev/pts must work. On a machine rung of
agent-box and agent-box-dev, the swap file must be on, with vm.swappiness 100 and
vm.page-cluster 0. Prints one line per rung and one per fault. A line
with none of "cycles", "failed_mounts" and "devpts" comes from a release
before the systemd checks (T-042): it passes those three checks with a
note. A line with none of "swap_kib", "swappiness" and "page_cluster"
(also T-042) passes the swap checks with a note. A line with one field
of a group gets each check of that group.

Exit codes: 0 the rungs agree, 1 a fault, 64 usage.
"""
import json
import os
import sys


def main(argv):
    if len(argv) < 2:
        print("usage: compare.py RUNG.json...", file=sys.stderr)
        return 64
    faults, ref = [], None
    for path in argv[1:]:
        rung = os.path.basename(path).removesuffix(".json")
        try:
            d = json.load(open(path))
        except (OSError, ValueError) as e:
            faults.append(f"{rung}: {e}")
            continue
        u, k, r = d.get("userland", {}), d.get("kernel", {}), d.get("rung", {})
        print(f"compare: {rung}: kernel {k.get('release')}, virt {r.get('virt')}, "
              f"failed units [{r.get('failed_units', '')}], cycles {r.get('cycles')}, "
              f"failed mounts {r.get('failed_mounts')}, /tmp {r.get('tmp')}")
        if ref is None:
            ref = (rung, u)
        elif u != ref[1]:
            keys = sorted(x for x in set(u) | set(ref[1]) if u.get(x) != ref[1].get(x))
            faults.append(f"{rung}: the userland differs from {ref[0]} in {', '.join(keys)}")
        legacy = not any(x in r for x in ("cycles", "failed_mounts", "devpts"))
        if legacy:
            print(f"compare: {rung}: no systemd unit fields (a release before T-042)")
        if not legacy and r.get("cycles") != 0:
            faults.append(f"{rung}: ordering cycles: {r.get('cycles')!r}, not 0")
        if rung != "container":
            want = {"zswap": "Y", "compressor": "zstd", "tcp_cc": "bbr", "qdisc": "fq"}
            for key, val in want.items():
                if k.get(key) != val:
                    faults.append(f"{rung}: kernel {key} is {k.get(key)!r}, not {val!r}")
            if r.get("failed_units"):
                faults.append(f"{rung}: failed units: {r['failed_units']}")
            if not legacy and r.get("failed_mounts") != 0:
                faults.append(f"{rung}: failed mounts: {r.get('failed_mounts')!r}, not 0")
            if not legacy and r.get("devpts") is not True:
                faults.append(f"{rung}: /dev/pts does not work (devpts {r.get('devpts')!r})")
            noswap = "swap_kib" not in r and not any(x in k for x in ("swappiness", "page_cluster"))
            if noswap and u.get("image") in ("agent-box", "agent-box-dev"):
                print(f"compare: {rung}: no swap fields (a release before T-042)")
            elif u.get("image") in ("agent-box", "agent-box-dev"):
                for key, val in {"swappiness": "100", "page_cluster": "0"}.items():
                    if k.get(key) != val:
                        faults.append(f"{rung}: vm {key} is {k.get(key)!r}, not {val!r}")
                if not isinstance(r.get("swap_kib"), int) or r["swap_kib"] <= 0:
                    faults.append(f"{rung}: no swap (swap_kib {r.get('swap_kib')!r})")
    for f in faults:
        print(f"compare: {f}")
    if not faults:
        print(f"compare: {len(argv) - 1} rungs agree; userland {json.dumps(ref[1], sort_keys=True)}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
