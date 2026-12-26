#!/bin/bash
# loop.sh SECONDS_UP PROJECTS N: the h1 pattern (up, wait, down, for ever; docker stats; a reader of the cgroup files) and the job of h2: many small
# commits of PostgreSQL (pgbench) while the stack is up, then a write of 40 to 75 MB, then the 6 containers are removed and made again.
cd /root/cl; up=${1:-15} par=${2:-1}; export N=${3:-5}
mkdir -p /seed/beat; mountpoint -q /seed/beat || mount -t hostfs -o /beat beat /seed/beat 2>/dev/null || mount -t hostfs -o /beat none /seed/beat 2>/dev/null
( while :; do date +%s >/seed/beat/t.n; mv /seed/beat/t.n /seed/beat/t; sleep 0.5; done ) &
( cd /sys/class/net/eth0 && while :; do echo "$(cat statistics/tx_dropped statistics/rx_dropped statistics/tx_errors statistics/tx_packets carrier_changes operstate | tr '\n' ' ')" >/seed/beat/net.n; mv /seed/beat/net.n /seed/beat/net; sleep 0.5; done ) &
( while :; do dmesg | grep -E "eth0|vec0|vector|NETDEV" | grep -vE "veth|br-|docker|Kernel command|vector state" | tail -n 1000 >/seed/beat/netlog.m; mv /seed/beat/netlog.m /seed/beat/netlog.eth; sleep 3; done ) &
( while :; do dmesg | grep -E "BUG|WARNING|rcu: INFO|Bad " >/seed/beat/faults.n; mv /seed/beat/faults.n /seed/beat/faults; sleep 30; done ) &
( while :; do docker stats --no-stream >/dev/null 2>&1; sleep 1; done ) &
( while :; do cat $(find /sys/fs/cgroup -name memory.stat -o -name cpu.stat -o -name memory.current -o -name io.stat 2>/dev/null) >/dev/null 2>&1; sleep 0.2; done ) &
one() { r=0; while :; do r=$((r+1)); docker compose -p p$1 up -d >/tmp/up$1 2>&1; a=$?; t=$((up/4+RANDOM%up))
    docker exec p$1-source-db-1 pgbench -U postgres -i -s 2 -q postgres >/tmp/pgi$1 2>&1; docker exec p$1-source-db-1 pgbench -U postgres -c 2 -T $t postgres >/tmp/pg$1 2>&1; b=$?
    j=$(docker logs p$1-worker-1 2>/dev/null | grep -c "^[0-9]"); mb=$((40+RANDOM%36)); dd if=/dev/urandom of=/root/w$1 bs=64k count=$((mb*16)) 2>/dev/null; w=$?
    docker compose -p p$1 down -v -t ${T:-2} >/tmp/down$1 2>&1; echo "$(date -u +%T) p$1 round $r up=$a down=$? pgbench=$b $(sed -n 's/^tps = \([0-9]*\).*/\1/p' /tmp/pg$1) tps write=$w $mb MB job=$j up $(cut -d. -f1 /proc/uptime) s"; done; }
for i in $(seq $par); do one $i >>/seed/beat/loop.log 2>&1 & sleep 3; done; wait
