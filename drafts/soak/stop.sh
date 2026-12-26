#!/bin/bash
# stop.sh: ends the troubles and the load, powers the guest off, looks at its disk with e2fsck (it changes nothing), and prints the result
cd "$(dirname "$0")" || exit 1; for i in $(seq 150); do [ -e trouble.on ] || break; sleep 1; done; rm -f trouble.yes
for s in trouble.py netload.py; do for p in $(ps -eo pid=,args= | awk -v s=$s '$2=="python3" && $4==s {print $1}'); do kill $p; done; done; echo "$(date -u +%FT%TZ) stop.sh: logins $(cat soak.count); net $(cat net.count 2>/dev/null)" >>soak.log
P=$(cat run/soak/pid); if [[ "$(tr '\0' ' ' </proc/$P/cmdline 2>/dev/null)" == "$PWD/run/soak/linux "* ]]; then for i in soakkeep.sh soakcount.sh; do for p in $(ps -eo pid=,args= | awk -v s=$i '$2=="bash" && $3==s && NF==3 {print $1}'); do kill $p; done; done; kill $P; fi	# SIGTERM: the guest powers off in order
for i in $(seq 120); do grep -q ' end exit' run/soak/life && break; sleep 1; done; tail -1 run/soak/life; sleep 1; ! kill -0 "$(cat run/soak/passt.pid)" 2>/dev/null || kill "$(cat run/soak/passt.pid)"
PATH=$PATH:/usr/sbin:/sbin; if command -v e2fsck >/dev/null; then e2fsck -fn run/soak/disk >fsck.txt 2>&1; echo "e2fsck: exit $?" >>fsck.txt; elif docker image inspect ankane/pgvector:v0.5.1 >/dev/null 2>&1; then	# e2fsck 1.47 from an image that the load needs anyway; the disk is read-only for it
	docker run --rm --network none --user 0 -v "$PWD/run/soak:/d:ro" --entrypoint /usr/sbin/e2fsck ankane/pgvector:v0.5.1 -fn /d/disk >fsck.txt 2>&1; echo "e2fsck: exit $?" >>fsck.txt
else echo "e2fsck: not here" >fsck.txt; fi; tail -3 fsck.txt; ./result.sh
