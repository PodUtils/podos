#!/bin/bash
# start.sh KERNEL: the soak from disk.ready
cd "$(dirname "$0")" || exit 1; L=$PWD/soak.log; rm -f soak.count trouble.on trouble.log soak.console net.count net.log passt.on passt.last fault trouble.yes burst.count fsck.txt trouble.err net.err; echo "$(date -u +%FT%TZ) start, kernel $1 $(sha256sum "$1" | cut -c1-16), passt $(sha256sum passt-linux-amd64 | cut -c1-16)" >$L
(setsid nohup ./vm.sh "$1" >vm.log 2>&1 </dev/null &); sleep 3; for i in $(seq 60); do ./g.sh true 2>/dev/null && break; sleep 2; done; echo "$(date -u +%FT%TZ) up: $(./g.sh uname -v)" >>$L
./g.sh 'resize2fs /dev/ubda 2>&1 | tail -1; df -h / | tail -1' >>$L; echo "the queue of eth0: $(./g.sh 'tc qdisc show dev eth0; cat /proc/sys/net/core/default_qdisc' | tr "\n" " ")" >>$L; ./g.sh 'cat >/root/cl/loop.sh' <loop.sh; ./g.sh 'cat >/root/cl/netsrv.py' <netsrv.py
./g.sh 'setsid nohup python3 /root/cl/netsrv.py >/root/netsrv.err 2>&1 </dev/null & sleep 1; cat /root/netsrv.err'
./g.sh 'mkdir -p /seed/beat; setsid nohup bash /root/cl/loop.sh 240 2 5 >/root/loop.err 2>&1 </dev/null & sleep 1'; sleep 5; (setsid nohup bash soakkeep.sh >soakkeep.err 2>&1 </dev/null &); sleep 45; cat $L soak.count trouble.log
