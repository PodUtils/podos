#!/bin/bash
# soak.sh KERNEL PASST DISK.zst [MINUTES]: the whole soak with one command. DISK.zst is needed one time only (disk.ready stays). After MINUTES of plain load
# (20) the troubles begin. It returns when the soak runs. Then: ./result.sh at any time, ./stop.sh for the end.
set -e; [ $# -ge 3 ] || { sed -n 2,3p "$0"; exit 64; }; k=$(realpath "$1") p=$(realpath "$2") z=$3; [ -f "$z" ] && z=$(realpath "$z"); m=${4:-20}; cd "$(dirname "$0")"
! { [ -f run/soak/pid ] && kill -0 "$(cat run/soak/pid)" 2>/dev/null; } || { echo "a soak runs here already: ./stop.sh first"; exit 1; }
for c in docker python3 ssh ssh-keygen setsid zstd; do command -v $c >/dev/null || { echo "missing on this machine: $c"; exit 1; }; done
[ "$k" = "$PWD/linux" ] || install -m 755 "$k" linux; [ "$p" = "$PWD/passt-linux-amd64" ] || install -m 755 "$p" passt-linux-amd64; chmod 755 ./*.sh
if [ ! -f disk.ready ] || [ "$(cat disk.from 2>/dev/null)" != "$(basename "$z")" ]; then [ -f images.tar ] || bash images.sh; bash prepare.sh linux "$z"; basename "$z" >disk.from; rm -f images.tar; fi
# the logs of the last soak stay, in old/DATE
if [ -f soak.log ]; then o=old/$(date -u +%Y%m%d-%H%M%S); mkdir -p "$o"; cp soak.log soak.count trouble.log net.log net.count burst.count fsck.txt run/soak/life run/soak/console run/soak/passt.log run/soak/beat/{loop.log,faults,net,netlog.eth} "$o/" 2>/dev/null || true; ./result.sh >"$o/result.txt" 2>&1 || true; fi
bash start.sh linux; [ -s run/soak/beat/t ] || { echo "the load did not start: see start.log, run/soak/console"; exit 1; }
(setsid nohup bash -c "sleep $((m*60)); kill -0 \$(cat run/soak/pid) && touch trouble.yes" >/dev/null 2>&1 </dev/null &); echo "the soak runs; the troubles begin in $m minutes"
