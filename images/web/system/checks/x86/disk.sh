#!/bin/bash
# SPDX-License-Identifier: 0BSD
# Build the read-only test disk in the specified work directory.
set -euo pipefail
if (( $# < 1 || $# > 2 )) || [[ $# == 2 && $2 != --appimages ]]; then
    echo "usage: disk.sh WORK [--appimages]" >&2
    exit 64
fi
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "${1:?usage: disk.sh WORK}"
cd "$1"
mkdir -p dl
stage=$(mktemp -d "$PWD/stage.XXXXXX")
trap 'rm -r -- "$stage"' EXIT
root=$stage/root
mkdir -p "$root"/{arm,amd64,packages}
fetch_package() {
    local sha=$1 url=$2 file=dl/${2##*/}
    if ! { test -f "$file" && echo "$sha  $file" | sha256sum --check --status; }; then
        curl -qfLsS --retry 2 --max-time 180 "$url" -o "$stage/package"
        echo "$sha  $stage/package" | sha256sum --check --status || {
            echo "wrong SHA-256 for ${url##*/}" >&2
            return 1
        }
        mv "$stage/package" "$file"
    fi
    echo "$file: OK"
}
while read -r sha url; do
    fetch_package "$sha" "$url"
    file=dl/${url##*/}
    case "$file" in
        */box64_*|*_all.deb) cp "$file" "$root/packages/" ;;
    esac
    case "$file" in
        *_all.deb) ;;
        *_amd64.deb) dpkg-deb -x "$file" "$root/amd64" ;;
        */qemu-user_*) dpkg-deb --fsys-tarfile "$file" |
            tar -x -C "$root/arm" ./usr/bin/qemu-x86_64 ;;
        *) dpkg-deb -x "$file" "$root/arm" ;;
    esac
done < "$here/packages.lock"
(cd "$root/packages" && dpkg-scanpackages . /dev/null > Packages)
ln -s usr/lib "$root/amd64/lib"
ln -s usr/lib64 "$root/amd64/lib64"
for target in x86_64 aarch64; do
    clang --target="$target-linux-gnu" -fuse-ld=lld -static -nostdlib -O2 \
        "$here/loop.c" "$here/start.S" -o "$root/loop-$target"
done
mkdir "$root/linked"
clang --target=x86_64-linux-gnu -fuse-ld=lld -shared -fPIC -nostdlib -O2 \
    "$here/loop.c" -o "$root/linked/libtrial.so"
clang --target=x86_64-linux-gnu -fuse-ld=lld -nostdlib -Wl,-rpath,\$ORIGIN \
    -Wl,--dynamic-linker=/lib64/ld-linux-x86-64.so.2 \
    "$here/start.S" -L"$root/linked" -ltrial -o "$root/linked/probe"
python3 -c 'import sys; sys.stdout.buffer.write(bytes(range(251))*4178)' > "$root/input"
size=128M
if [[ ${2:-} == --appimages ]]; then
    mkdir "$root/appimages"
    while read -r sha url; do
        fetch_package "$sha" "$url"
        cp "dl/${url##*/}" "$root/appimages/"
    done < "$here/appimages.lock"
    cp "$here/edit.sh" "$root/appimages/"
    size=160M
fi
truncate -s "$size" "$stage/disk"
mke2fs -q -t ext4 -L x86trial -d "$root" -F "$stage/disk"
mv "$stage/disk" trial.ext4
