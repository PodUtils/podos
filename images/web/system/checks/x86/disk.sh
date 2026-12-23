#!/bin/bash
# SPDX-License-Identifier: 0BSD
# Build the read-only test disk in the specified work directory.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "${1:?usage: disk.sh WORK}"
cd "$1"
mkdir -p dl
stage=$(mktemp -d "$PWD/stage.XXXXXX")
trap 'rm -r -- "$stage"' EXIT
root=$stage/root
mkdir -p "$root"/{arm,amd64}
while read -r sha url; do
    file=dl/${url##*/}
    if ! test -f "$file"; then
        curl -qfLsS --retry 2 --max-time 180 "$url" -o "$stage/package"
        echo "$sha  $stage/package" | sha256sum --check --status
        mv "$stage/package" "$file"
    fi
    echo "$sha  $file" | sha256sum --check
    case "$file" in
        *_amd64.deb) dpkg-deb -x "$file" "$root/amd64" ;;
        */qemu-user_*) dpkg-deb --fsys-tarfile "$file" |
            tar -x -C "$root/arm" ./usr/bin/qemu-x86_64 ;;
        *) dpkg-deb -x "$file" "$root/arm" ;;
    esac
done < "$here/packages.lock"
ln -s usr/lib "$root/amd64/lib"
ln -s usr/lib64 "$root/amd64/lib64"
for target in x86_64 aarch64; do
    clang --target="$target-linux-gnu" -fuse-ld=lld -static -nostdlib -O2 \
        "$here/loop.c" "$here/start.S" -o "$root/loop-$target"
done
python3 -c 'import sys; sys.stdout.buffer.write(bytes(range(251))*4178)' > "$root/input"
truncate -s 128M "$stage/disk"
mke2fs -q -t ext4 -L x86trial -d "$root" -F "$stage/disk"
mv "$stage/disk" trial.ext4
