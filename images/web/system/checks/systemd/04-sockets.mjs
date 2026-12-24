// SPDX-License-Identifier: 0BSD
// Check 4: an idle socket starts its service, and the service answers.
export default {
	title: "socket activation: a connection starts the service, which answers",
	async run({ t, shared }) {
		const m = await shared();
		await m.must(`d=/run/systemd/system
cat >$d/t4-each.socket <<'E'
[Socket]
ListenStream=127.0.0.1:7401
Accept=yes
E
cat >$d/t4-each@.service <<'E'
[Service]
ExecStart=/bin/sh -c 'read -r x; echo "$x" | tr a-z A-Z'
StandardInput=socket
StandardOutput=socket
E
cat >$d/t4-one.socket <<'E'
[Socket]
ListenStream=/run/t4-one.sock
ListenStream=[::1]:7402
E
cat >$d/t4-one.service <<'E'
[Service]
ExecStart=/usr/bin/python3 -I /run/t4-one.py
E
cat >/run/t4-one.py <<'E'
import os, select, socket
fds = [socket.socket(fileno=3 + i) for i in range(int(os.environ["LISTEN_FDS"]))]
while True:
    for s in select.select(fds, [], [])[0]:
        c, _ = s.accept()
        c.sendall(b"pid %d\\n" % os.getpid())
        c.close()
E
systemctl daemon-reload; systemctl start t4-each.socket t4-one.socket`);
		const r = await m.sh(`exec 5<>/dev/tcp/127.0.0.1/7401; echo hello >&5; timeout 20 head -n 1 <&5`);
		t.ok("Accept=yes: one instance for each connection", r.out === "HELLO", r.err || r.out);
		t.ok("Accept=no: the service is not active before a connection", (await m.sh("systemctl is-active t4-one.service")).out === "inactive");
		const ask = `python3 -I -c 'import socket,sys
a=sys.argv[1]
s=socket.socket(socket.AF_UNIX if a[0]=="/" else socket.AF_INET6)
s.settimeout(60)
s.connect(a if a[0]=="/" else ("::1",int(a)))
print(s.recv(99).decode().strip())' `;
		const a = await m.sh(`${ask}/run/t4-one.sock`);
		t.ok("Accept=no: the first connection starts it (unix socket)", /^pid \d+$/.test(a.out), a.err || a.out);
		const b = await m.sh(`${ask}7402`);
		t.ok("the same process serves the second socket (IPv6 loopback)", b.out === a.out, b.err || b.out);
		t.ok("the PID is the main PID of the service", a.out === `pid ${await m.must("systemctl show -P MainPID t4-one.service")}`);
		await m.sh("systemctl stop t4-each.socket t4-one.socket t4-one.service; rm -f /run/t4-* /run/systemd/system/t4-*; systemctl daemon-reload");
	},
};
