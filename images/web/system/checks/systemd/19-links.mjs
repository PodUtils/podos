// SPDX-License-Identifier: 0BSD
// Check 19: after a move to another host process the connections through the
// old one end, so that a program that only receives does not wait for ever.
const HOLD = `import socket, sys
s = socket.create_connection((sys.argv[1], 7000), 10); print("open", flush=True)
try: print("end" if s.recv(1) == b"" else "data", flush=True)
except OSError as e: print(e.errno, flush=True)`;
const SERVE = `import socket
s = socket.create_server(("0.0.0.0", 7000)); k = []
while True: k.append(s.accept())`;
export default {
	title: "links: resume --new-link ends the connections through the host, and no other",
	async run({ t, cfg, host, Machine }) {
		const m = await Machine.start(host, { disk: "links" });
		await m.booted();
		t.ok("the descriptor names the ability", cfg.machine.agent.abilities?.includes("new-link"), JSON.stringify(cfg.machine.agent));
		// "out" is a host behind a router; its far address is on no link of the machine.
		await m.must(`ip netns add out; ip link add t0 type veth peer name t1 netns out; ip addr add 192.0.2.1/24 dev t0; ip link set t0 up
			ip -n out addr add 192.0.2.2/24 dev t1; ip -n out link set t1 up; ip -n out link set lo up; ip -n out addr add 198.51.100.1/32 dev lo; ip route add 198.51.100.0/24 via 192.0.2.2`);
		await m.must(`cat >/run/hold.py <<'E'
${HOLD}
E
cat >/run/serve.py <<'E'
${SERVE}
E
systemd-run -q --unit=t19-here python3 /run/serve.py; systemd-run -q --unit=t19-out -p NetworkNamespacePath=/run/netns/out python3 /run/serve.py`);
		await m.until("ss -Hltn | grep -q :7000 && ip netns exec out ss -Hltn | grep -q :7000", 20000);
		const to = { far: "198.51.100.1", near: "192.0.2.2", own: "127.0.0.1" };
		for (const [k, a] of Object.entries(to)) await m.must(`systemd-run -q --unit=t19-${k} sh -c 'python3 /run/hold.py ${a} >/run/t19-${k} 2>&1'`);
		const read = async () => Object.fromEntries((await m.must("for k in far near own; do echo $k $(cat /run/t19-$k); done")).split("\n").map((l) => [l.split(" ")[0], l.split(" ").slice(1).join(" ")]));
		await m.until("cat /run/t19-far /run/t19-near /run/t19-own | grep -c open | grep -qx 3", 20000);
		const before = await read(), plain = await m.mustOp("--same-network resume"), same = await read();
		t.ok("without the option each connection stays", Object.values(before).every((x) => x === "open") && Object.values(same).every((x) => x === "open") && !("ended" in plain), JSON.stringify([before, plain, same]));
		const r = await m.mustOp("--same-network --new-link resume");
		await m.until("grep -q '[0-9]' /run/t19-far", 5000);
		const after = await read();
		t.ok("with it the program with a far connection gets ECONNABORTED at once", after.far === "open 103" && r.ended === 1, JSON.stringify([r, after]));
		t.ok("connections to the machine itself and to a network of containers stay", after.near === "open" && after.own === "open", JSON.stringify(after));
		// A program can be quicker than the host with its call: it connects as soon
		// as Linux runs again. The old connection had an answer just before the save.
		if (cfg.machine.agent.abilities.includes("new-link-ms")) {
			const open = (k) => `systemd-run -q --unit=t19-${k} sh -c 'python3 /run/hold.py ${to.far} >/run/t19-${k} 2>&1'; for i in $(seq 100); do grep -q open /run/t19-${k} && exit; sleep 0.05; done; exit 1`;
			await m.must(open("old"));
			await m.snapshot("links");
			const u = await Machine.start(host, { disk: "links", restore: "links" }), from = performance.now();
			await u.must(open("new"));
			const x = await u.mustOp(`--same-network --new-link=${Math.floor(performance.now() - from)} resume`);
			await u.until("grep -q '[0-9]' /run/t19-old", 5000);
			const got = (await u.must("cat /run/t19-old; echo -; cat /run/t19-new; echo -; cat /run/t19-near")).replaceAll("\n", " ");
			t.ok("with the time since the return the old connection ends, and the new one stays", got === "open 103 - open - open" && x.ended === 1, JSON.stringify([x, got, (await u.sh("ss -tinH")).out]));
			await u.kill();
		} else await m.kill();
	},
};
