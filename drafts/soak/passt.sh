#!/bin/bash
# passt.sh: passt for the machine in run/soak, always with the same words
B=$(cd "$(dirname "$0")" && pwd); cd "$B/run/soak" || exit 1; echo $$ >passt.pid
exec "$B/passt-linux-amd64" -f -s "$PWD/net.sock" --seqpacket --no-namespaces --fence -4 -a 192.168.127.2 -n 255.255.255.0 -g 192.168.127.1 --no-map-gw --no-dhcp --dns-forward 192.168.127.1 -m 65520 \
	-t 127.0.0.1/2241:22 -t 127.0.0.1/2243:9000 -u 127.0.0.1/2244:9001 >>passt.log 2>&1
