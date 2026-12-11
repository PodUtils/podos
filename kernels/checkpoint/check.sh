#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Usage: sh check.sh UML-LINUX UMl-UTILITIES-BIN REFLINK-DIR
# All files belong to this test. The caller owns the reflink file system.
set -eu
[ "$#" -eq 3 ] || exit 64
kernel=$(realpath "$1")
bin=$(realpath "$2")
here=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
disk=$(mktemp -d "$3/disk.XXXXXXXX")
work=$(mktemp -d /tmp/umlcap.XXXXXXXX)
log=$work/console
launcher=
cleanup() {
    if [ -n "$launcher" ]; then
        timeout -k 1 3 "$bin/uml_mconsole" "$work/uml/cap/mconsole" halt >/dev/null 2>&1 || :
        kill "$launcher" 2>/dev/null || :
        wait "$launcher" 2>/dev/null || :
    fi
    rm -rf "$work" "$disk"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
mkdir "$work/root" "$work/uml"
cc -static -Os -s -Wall -Wextra -Werror -o "$work/root/init" "$here/guest.c"
(cd "$work/root"; printf 'init\n' | cpio --quiet -H newc -o) >"$work/initrd"
base=$disk/base
cow=$disk/system.cow
saved=$disk/checkpoint.cow
truncate -s 16M "$base"
chmod 444 "$base"
sum=$(sha256sum "$base" | cut -d' ' -f1)
"$bin/uml_mkcow" "$cow" "$base"
timeout -k 3 160 "$kernel" mem=128M "uml_dir=$work/uml" umid=cap "ubd0=$cow,$base" \
    "initrd=$work/initrd" rdinit=/init con=null con0=fd:0,fd:1 </dev/null >"$log" 2>&1 &
launcher=$!
i=0
until grep -q '^CHECKPOINT-FIXTURE-READY' "$log"; do
    i=$((i+1))
    if [ "$i" -ge 600 ] || ! kill -0 "$launcher" 2>/dev/null; then cat "$log" >&2; exit 1; fi
    sleep .1
done
capture() {
    python3 -I "$here/capture.py" "$work/uml/cap" "$cow" "$1" "$2" \
        --base-sha256 "$3" --mconsole "$bin/uml_mconsole"
}
reject() {
    if capture "$2" "$3" "$4" >"$work/fail.out" 2>"$work/fail.err"; then
        echo "unexpected capture: $1" >&2; exit 1
    fi
    grep -F -- "$1" "$work/fail.err" >/dev/null || { cat "$work/fail.err" >&2; exit 1; }
}
reject "SHA-256 mismatch" "$base" "$saved" "$(printf %064d 0)"
cp -p "$base" "$disk/other-base"
reject "does not use the supplied" "$disk/other-base" "$saved" "$sum"
reject "same-filesystem reflink" "$base" "$work/cross-fs" "$sum"
test ! -e "$work/cross-fs"
test ! -e "$saved"
capture "$base" "$saved" "$sum" >"$work/receipt.json"
# Check the single published inode/receipt and the data read by a real COW reader.
python3 -I - "$work/receipt.json" "$saved" "$base" <<'PY'
from pathlib import Path
import hashlib, json, sys
r, cow, base = map(Path, sys.argv[1:])
rec = json.loads(r.read_text())
for name, path in (("cow", cow), ("base", base)):
    assert hashlib.sha256(path.read_bytes()).hexdigest() == rec[name + "_sha256"]
    assert path.stat().st_size == rec[name + "_bytes"]
assert cow.stat().st_mode & 0o777 == 0o400
assert rec["base_mtime_ns"] == base.stat().st_mtime_ns
PY
reject "output already exists" "$base" "$saved" "$sum"
"$bin/uml_moo" -b "$base" "$saved" "$disk/merged"
python3 -I - "$disk/merged" <<'PY'
import sys
with open(sys.argv[1], "rb") as f:
    f.seek(4096)
    assert f.read(512) == b"Q" * 512
PY
# Management commands from the production helper never stop or resume a VM.
timeout 4 "$bin/uml_mconsole" "$work/uml/cap/mconsole" version 2>/dev/null | grep '^OK Linux '
echo 'checkpoint: live UML ubd0 on a reflink file system; receipt, guest marker and refusal controls pass'
