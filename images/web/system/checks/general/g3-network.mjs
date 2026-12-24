// SPDX-License-Identifier: 0BSD
// General check 3: the network of the host page.
export default {
	title: "network: an address, a route, a name server, and the loopback",
	async run({ t, host, Machine }) {
		const sh = { shell: "sh" };
		const m = await Machine.start(host, { disk: "g-net" });
		await m.ready();
		t.ok("a link has the address of the host's network, and a default route", await m.until("ip -4 addr | grep -q 'inet 10\\.' && ip -4 route | grep -q '^default'", 60000, sh), (await m.sh("ip addr; ip route", sh)).out);
		t.ok("there is a name server", (await m.sh("grep -q '^nameserver' /etc/resolv.conf", sh)).ok);
		t.ok("the loopback is up", (await m.sh("ip link show lo | grep -q LOWER_UP && ip addr show lo | grep -q 'inet 127.0.0.1'", sh)).ok, (await m.sh("ip addr show lo", sh)).out);
		await m.kill();
	},
};
