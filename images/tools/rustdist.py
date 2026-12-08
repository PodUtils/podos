#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Print the dist files of one Rust toolchain that a rustup install needs.

    rustdist.py MANIFEST HOST TARGET...

MANIFEST is a channel manifest of static.rust-lang.org (pinned by SHA-256
in images/pin.env). The output has one line "URL SHA256" for each of rustc,
cargo, rust-std, clippy and rustfmt of HOST, and for rust-std of each
TARGET. The manifest holds the SHA-256 of each file, so the pin of the
manifest pins each file. images/build.sh puts these files in a local dist
mirror, and rustup installs from that mirror with no network.

Exit codes: 0 done, 1 the manifest lacks a file, 64 usage.
"""
import sys
import tomllib

HOST_PKGS = ["rustc", "cargo", "rust-std", "clippy-preview", "rustfmt-preview"]


def main(argv):
    if len(argv) < 3:
        print("usage: rustdist.py MANIFEST HOST TARGET...", file=sys.stderr)
        return 64
    try:
        with open(argv[1], "rb") as f:
            m = tomllib.load(f)
    except (OSError, tomllib.TOMLDecodeError) as e:
        print(f"rustdist: {argv[1]}: {e}", file=sys.stderr)
        return 1
    want = [(p, argv[2]) for p in HOST_PKGS] + [("rust-std", t) for t in argv[3:]]
    rc = 0
    for pkg, triple in want:
        t = m.get("pkg", {}).get(pkg, {}).get("target", {}).get(triple, {})
        url, sha = t.get("xz_url"), t.get("xz_hash")
        if not t.get("available") or not url or not sha:
            print(f"rustdist: the manifest has no {pkg} for {triple}", file=sys.stderr)
            rc = 1
            continue
        print(url, sha)
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv))
