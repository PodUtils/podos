#!/bin/bash
# soakkeep.sh: keeps soakcount.sh alive while the guest lives, says when it was gone, and writes the end of the guest into soak.console
cd "$(dirname "$0")" || exit 1; exec 9>soak.keep.lock; flock -n 9 || exit 0; L=$PWD/soak.log
gone() { echo $(( $(date +%s)-$(stat -c %Y soak.count 2>/dev/null || date +%s) )); }
first=1
while :; do
  g=$(gone); [ -n "$first" ] || [ "$g" -ge 100 ] || echo "$(date -u +%FT%TZ) the counting had ended (code $rc), the last count is $g s old; it starts again" >>$L; first=
  [ "$g" -lt 100 ] || echo "$(date -u +%FT%TZ) the counting was gone for $g s and starts again" >>$L
  bash soakcount.sh 9>&- & c=$!
  while kill -0 $c 2>/dev/null; do sleep 5; [ -e fault ] || ps -eo args= | grep -q "[p]ython3 -I netload.py" || (setsid nohup python3 -I netload.py >>net.err 2>&1 9>&- </dev/null &)
  [ ! -e trouble.yes ] || [ -e fault ] || ps -eo args= | grep -q "[p]ython3 -I trouble.py" || { kill -0 "$(cat run/soak/pid)" 2>/dev/null && { rm -f trouble.on; (setsid nohup python3 -I trouble.py >>trouble.err 2>&1 9>&- </dev/null &); sleep 2; }; }; if [ "$(gone)" -gt 240 ] && kill -0 "$(cat run/soak/pid)" 2>/dev/null; then echo "$(date -u +%FT%TZ) the counting hangs: ended" >>$L; kill $c; sleep 2; fi; done
  wait $c; rc=$?; [ $rc != 7 ] || break; sleep 2
done
sleep 2; echo "$(date -u +%FT%TZ) THE KERNEL ENDED: $(tail -1 run/soak/life)" >>$L
{ echo "== end: $(tail -1 run/soak/life)"; echo "== um: lines"; grep -a "^um:" run/soak/console; echo "== the last 100 lines"; tail -n 100 run/soak/console; } >soak.console; echo SOAK-ENDED >>$L
