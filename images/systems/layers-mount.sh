#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Mount the finished layers as a machine does, with the overlayfs of a real
# kernel, and compare each path with the reference root.
#
#   images/systems/layers-mount.sh REFERENCE.tar DIR TOP FEATURE... BASE.tar
#
# DIR has TOP.erofs and FEATURE.erofs; the features are in the order of their
# numbers, the lowest first. Needs docker, and erofs and loop devices in the
# kernel of the host. Exit codes: 0 the same, 1 a path differs.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
if [ "$1" != in-container ]; then
	. "$repo/images/pin.env"
	tag="podos-image-build:$(cat "$repo/images/tools/Dockerfile" "$repo/images/pin.env" | sha256sum | cut -c1-12)"
	base=${!#}
	exec docker run --rm --privileged -v "$repo:$repo:ro" -v "$2:$2:ro" -v "$(dirname "$1"):$(dirname "$1"):ro" -v "$(dirname "$base"):$(dirname "$base"):ro" \
		"$tag" "$here/layers-mount.sh" in-container "$@"
fi
shift
reference=$1 dir=$2 base=${!#}
shift 2
mkdir -p /m/base /m/root
mount -t tmpfs -o size=8g tmpfs /m/base
tar -xpf "$base" --numeric-owner --xattrs --xattrs-include='*' -C /m/base
lower=/m/base
while [ $# -gt 1 ]; do
	[ -n "${top:-}" ] || { top=$1; shift; continue; }
	mkdir "/m/$1"
	mount -t erofs -o ro,loop "$dir/$1.erofs" "/m/$1"
	lower="/m/$1:$lower"
	shift
done
mkdir /m/top
mount -t erofs -o ro,loop "$dir/$top.erofs" /m/top
mount -t overlay overlay -o "ro,lowerdir=/m/top:$lower,redirect_dir=off,index=off,xino=off,metacopy=off" /m/root
exec python3 -I - "$here" "$reference" /m/root <<'PY'
import hashlib, os, stat, sys
sys.path.insert(0, sys.argv[1])
import layers
want, root = layers.read(sys.argv[2]), sys.argv[3]
bad, seen, inodes = [], set(), {}
for d, dirs, files in os.walk(root):
    # The root itself is in no list of os.walk.
    for f in dirs + files + ([""] if d == root else []):
        p = os.path.join(d, f)
        n, s = os.path.relpath(p, root), os.lstat(p)
        if n == "usr/lib/kw-layer" or n.startswith("usr/lib/kw-layer/"):
            continue
        seen.add(n)
        if n not in want:
            bad.append(f"{n}: not in the reference")
            continue
        i, data, _ = want[n]
        kind = {stat.S_IFDIR: b"5", stat.S_IFLNK: b"2", stat.S_IFREG: b"0"}.get(stat.S_IFMT(s.st_mode), b"?")
        x = {} if kind == b"2" else {k: os.getxattr(p, k, follow_symlinks=False) for k in os.listxattr(p, follow_symlinks=False)}
        y = {k[len(layers.XATTR):]: v.encode("utf-8", "surrogateescape") for k, v in i.pax_headers.items() if k.startswith(layers.XATTR)}
        have = (kind, stat.S_IMODE(s.st_mode) if kind != b"2" else 0, s.st_uid, s.st_gid, int(s.st_mtime), x)
        need = (b"0" if data is not None else i.type, i.mode if kind != b"2" else 0, i.uid, i.gid, int(i.mtime), y)
        if have != need:
            bad.append(f"{n}: {have}, not {need}")
        elif kind == b"2" and os.readlink(p) != i.linkname:
            bad.append(f"{n}: another link")
        elif data is not None:
            inodes.setdefault((s.st_dev, s.st_ino), set()).add(n)
            with open(p, "rb") as f:
                if hashlib.sha256(f.read()).digest() != hashlib.sha256(data).digest():
                    bad.append(f"{n}: other content")
bad += [f"{n}: missing" for n in want if n not in seen]
have, need = {frozenset(g) for g in inodes.values() if len(g) > 1}, set(layers.groups(want).values())
bad += [f"hard links: {sorted(g)[:4]}" for g in have ^ need]
print(f"layers-mount: {len(seen)} paths, {len(need)} files with hard links, {len(bad)} differ")
print("\n".join(bad[:20]))
sys.exit(1 if bad else 0)
PY
