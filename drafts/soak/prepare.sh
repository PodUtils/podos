#!/bin/bash
# prepare.sh KERNEL DISK.zst: one time. The disk with the images of the containers and the reserve: disk.ready
set -e; cd "$(dirname "$0")"; echo "$(id -un), $(nproc) CPUs, $(free -g | awk '/Mem/{print $2}') GB, $(df -h . | awk 'END{print $4}') free, $(uname -r)"; chmod 755 passt-linux-amd64 "$1" ./*.sh
if command -v zstd >/dev/null; then zstd -dqf --long=27 --sparse "$2" -o base.img; else python3 -I -c 'import sys,compression.zstd' 2>/dev/null || { echo "no zstd here: unpack the disk elsewhere"; exit 1; }; fi
rm -f disk.ready reserve.at user; (setsid nohup ./vm.sh "$1" >vm.log 2>&1 </dev/null &); sleep 3
for u in root agent; do echo $u >user; for i in $(seq 40); do ./g.sh true 2>/dev/null && break 2; sleep 2; done; done; ./g.sh id -un
for i in $(seq 60); do ./g.sh docker info >/dev/null 2>&1 && break; sleep 2; done; T=1500 ./g.sh docker load <images.tar | tail -5
T=1500 ./g.sh "cat >/root/setup.sh && bash /root/setup.sh" <guest-setup.sh; ./g.sh "cat >/root/cl/loop.sh && chmod 755 /root/cl/loop.sh" <loop.sh; ./g.sh cat /root/reserve.at >reserve.at; cat reserve.at
./g.sh "sync; systemctl poweroff" || true; for i in $(seq 90); do kill -0 "$(cat run/soak/pid)" 2>/dev/null || break; sleep 1; done; tail -1 run/soak/life; mv run/soak/disk disk.ready; rm -f base.img; ls -las disk.ready; echo PREPARED
