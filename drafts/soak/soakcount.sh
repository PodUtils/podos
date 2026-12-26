#!/bin/bash
# soakcount.sh: a login each 30 s, and the age of the clock of the guest. soak.count: logins, failed, longest ms, and the same three beside a trouble
cd "$(dirname "$0")" || exit 1; L=$PWD/soak.log; W=run/soak; read -r n bad max hn hbad hmax <soak.count 2>/dev/null; n=${n:-0} bad=${bad:-0} max=${max:-0} hn=${hn:-0} hbad=${hbad:-0} hmax=${hmax:-0}
near() { [ -e trouble.on ] || [ $(( $(date +%s)-$(stat -c %Y trouble.log 2>/dev/null || echo 0) )) -lt 45 ]; }	# trouble.log gets a line at the end of each
while kill -0 "$(cat $W/pid)" 2>/dev/null; do
  h=; ! near || h=1; a=$(date +%s%3N); ./g.sh true 2>/dev/null; r=$?; t=$(( $(date +%s%3N)-a )); ! near || h=1
  if [ -n "$h" ]; then if [ $r = 0 ]; then hn=$((hn+1)); else hbad=$((hbad+1)); echo "$(date -u +%FT%TZ) a login did not get in beside a trouble" >>$L; fi; [ $t -le $hmax ] || hmax=$t
  else if [ $r = 0 ]; then n=$((n+1)); else bad=$((bad+1)); echo "$(date -u +%FT%TZ) a login failed" >>$L; fi; [ $t -le $max ] || max=$t; fi
  age=$(( $(date +%s)-$(cat $W/beat/t 2>/dev/null || echo 0) )); [ $age -lt 30 ] || [ -n "$h" ] || echo "$(date -u +%FT%TZ) the clock file is $age s old" >>$L
  echo "$n $bad $max $hn $hbad $hmax" >soak.count.n; mv soak.count.n soak.count
  c=$((c+1)); [ $((c % 20)) != 1 ] || echo "$(date -u +%FT%TZ) logins $n, failed $bad, longest $max ms; beside a trouble $hn, failed $hbad, longest $hmax ms; good rounds $(grep -c "up=0 down=0 pgbench=0 .*write=0" $W/beat/loop.log), other $(grep "round" $W/beat/loop.log | grep -vc "up=0 down=0 pgbench=0 .*write=0"), kernel faults $(grep -c . $W/beat/faults), troubles $(grep -c "it took" trouble.log); transfers good $(set -- $(cat net.count); echo "$1, GB $2, lost beside passt $3, lost alone $4, WRONG $5"); tx_dropped $(cut -d' ' -f1 $W/beat/net); $(tail -1 $W/beat/loop.log)" >>$L
  sleep 30
done; exit 7
