#!/bin/bash
# result.sh: the totals so far. It reads files only, so it works for a guest that has ended too. Exit code: 0 no fault, 1 a fault
cd "$(dirname "$0")" || exit 1; W=run/soak T=trouble.log L=$W/beat/loop.log; ok='up=0 down=0 pgbench=0 .*write=0'; bad=0
n() { grep -c "$@" 2>/dev/null; }; most() { grep -o "$1[0-9.]*" $T 2>/dev/null | grep -o '[0-9.]*$' | sort -n | tail -1; }
set -- $(cat soak.count) 0 0 0 0 0 0; [ "$2" = 0 ] || bad=1
s=$(date -d "$(awk '/start pid/{print $1; exit}' $W/life)" +%s); e=$(awk '/ end exit/{print $1}' $W/life | tail -1); e=$(date ${e:+-d "$e"} +%s)
echo "kernel and passt: $(grep -o 'kernel .*' soak.log | head -1)"; echo "state: $(tail -1 $W/life); hours: $(awk -v a=$((e-s)) 'BEGIN{printf "%.1f", a/3600}')"
g=$(n "$ok" $L); a=$(n round $L); echo "container rounds: $g good, $((a-g)) other; Spark with a result in $(n 'job=[1-9]' $L)"; [ $a = $g ] || bad=1
echo "logins: $1 good, $2 failed, longest $3 ms; beside a trouble $4 good, $5 not in, longest $6 ms"
set -- $(cat net.count 2>/dev/null) 0 0 0 0 0; echo "transfers: $1 good, $2 GB, WRONG $5; lost beside passt $3, lost alone $4 (a reset at 0 s after a restart of passt is known)"; [ "$5" = 0 ] || bad=1
echo "troubles: disk held $(n 'disk held' $T), process stopped $(n 'process [0-9]* stopped' $T), passt stopped $(n ' passt-stop:' $T), passt new $(n ' passt-new:' $T); ended the guest $(n 'HAS ENDED' $T)"; [ "$(n 'HAS ENDED' $T)" = 0 ] || bad=1
echo "clock of the guest stood still for at most $(most 'stood still for ') s; network again at most $(most 'network again after ') s; login after passt at most $(most 'a login after ') s"
for k in passt-stop passt-new; do awk -v k=$k '$1==k{n++; l+=$4; h+=$6; x+=$8} END{if(n) printf "connections through %s: %d lived, %d hung, %d lost in %d events\n",k,l,h,x,n}' burst.count 2>/dev/null; done
[ "$(awk '$1=="passt-stop"{h+=$6+$8} END{print h+0}' burst.count 2>/dev/null || echo 0)" = 0 ] || bad=1
echo "interface (tx_dropped rx_dropped tx_errors tx_packets carrier_changes state): $(cat $W/beat/net 2>/dev/null)"; f=$(n . $W/beat/faults); echo "faults in the kernel log: ${f:-0}"; [ "${f:-0}" = 0 ] || { bad=1; head -5 $W/beat/faults; }
[ ! -s fault ] || { bad=1; echo "FAULT: $(cat fault)"; }; u=$(grep -a '^um:' $W/console | grep -vc 'shares a core\|the host holds up'); echo "lines of the watcher other than \"the host holds up\": $u"; [ "$u" = 0 ] || bad=1
[ ! -f fsck.txt ] || { echo "e2fsck after the end: $(tail -1 fsck.txt)"; grep -q '^e2fsck: exit 0' fsck.txt || bad=1; }
[ $bad = 0 ] && echo "RESULT: no fault" || echo "RESULT: LOOK AT THE FAULTS ABOVE"; exit $bad
