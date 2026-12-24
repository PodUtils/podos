#!/bin/bash
# SPDX-License-Identifier: 0BSD
# Run with the two pinned Neovim files and GNU time in the current directory.
set -euo pipefail
export LC_ALL=C
test "$(id -u)" -ne 0
sha256sum --check --status <<'SUMS'
d0ecda5d55f9d3fade97bb0403b39b437f0ecd5e0fd1a45823f76d15fcf14df1  nvim-linux-arm64.appimage
7a4adf657f0b775ee4f4de6c94353b4a0548a3c6b31049a20538e05d4eea411a  nvim-linux-x86_64.appimage
SUMS
for arch in arm64 x86_64; do
    # These offsets belong to the two files checked above.
    case "$arch" in arm64) offset=793988 ;; x86_64) offset=944632 ;; esac
    ./time -f '%e %M' -o timing timeout -k 2 120 unsquashfs -no-progress -processors 1 \
        -offset "$offset" -d "$arch" "nvim-linux-$arch.appimage" >extract.log
    printf '%s unpack seconds and peak KiB: %s\n' "$arch" "$(cat timing)"
    for round in 1 2 3; do
        printf 'first line\n' >note.txt
        ./time -f '%e %M' -o timing timeout -k 2 60 \
            "$arch/AppRun" --headless -u NONE -i NONE -n note.txt \
            '+call append(1, "edited in Neovim")' '+wq' >edit.log 2>&1 ||
            { cat edit.log >&2; exit 1; }
        printf 'first line\nedited in Neovim\n' | cmp - note.txt
        printf '%s edit %d seconds and peak KiB: %s\n' "$arch" "$round" "$(cat timing)"
    done
done
