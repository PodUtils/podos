#!/bin/bash
# pcwatch.sh DIR-ON-THE-PC REMOTE-DIR SSH...: each minute the logs come to the PC; it ends when the guest has ended, a login failed, or nobody answers
out=$1 dir=$2; shift 2; mkdir -p "$out"; miss=0
while :; do
  if "$@" "cd $dir && { ps -eo args= | grep -q '^bash soakkeep.sh' || { tail -1 soak.log | grep -q SOAK-ENDED || { echo \"\$(date -u +%FT%TZ) the keeper was gone and starts again\" >>soak.log; (setsid nohup bash soakkeep.sh >soakkeep.err 2>&1 </dev/null &); }; }; mkdir -p copy; cp soak.log soak.count trouble.log run/soak/life run/soak/beat/loop.log run/soak/beat/faults run/soak/beat/net run/soak/beat/netlog.eth run/soak/passt.log net.count net.log burst.count fault run/soak/console copy/ 2>/dev/null; [ ! -f soak.console ] || cp soak.console copy/; tar czf - copy; }" >"$out/n.tgz" 2>/dev/null && tar xzf "$out/n.tgz" -C "$out" 2>/dev/null; then miss=0; date -u +%FT%TZ >"$out/last"
  else curl -sfm 15 -o /dev/null https://github.com && miss=$((miss+1)); fi
  c="$out/copy"; grep -q SOAK-ENDED "$c/soak.log" 2>/dev/null && { why="the guest has ended"; break; }; [ "$(cut -d' ' -f2 "$c/soak.count" 2>/dev/null || echo 0)" = 0 ] || { why="a login failed with no trouble beside it"; break; }
  [ ! -s "$c/fault" ] || { why="FAULT: $(tail -3 "$c/fault")"; break; }; [ ! -s "$c/faults" ] || { why="the kernel log has a fault: $(head -2 "$c/faults")"; break; }
  tail -4 "$c/soak.log" 2>/dev/null | grep -q "clock file is" && { why="the clock of the guest is old"; break; }; [ $miss -lt 15 ] || { why="the machine does not answer for 15 minutes, last copy $(cat "$out/last")"; break; }
  sleep 60
done; date -u; echo "$why"; tail -5 "$c/soak.log"; tail -4 "$c/trouble.log"; [ ! -f "$c/soak.console" ] || cut -c1-200 "$c/soak.console" | tail -130
