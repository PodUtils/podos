#!/bin/bash
# g.sh CMD: a command as root in the guest, 60 s at most
B=$(cd "$(dirname "$0")" && pwd); u=$(cat "$B/user" 2>/dev/null || echo root); [ "$u" = root ] || set -- "sudo -n bash -c $(printf %q "$*")"
exec timeout ${T:-60} ssh -F none -i "$B/key" -p 2241 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=25 -o BatchMode=yes $u@127.0.0.1 "$@"
