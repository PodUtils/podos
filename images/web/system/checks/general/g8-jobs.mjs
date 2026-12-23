// SPDX-License-Identifier: 0BSD
// General check 8: the guest tells the host which work of the user must not
// stop (serve, line j). A host freezes a machine that has none.
export default {
	title: "jobs: running, waiting for time or for a connection is work; a shell and an editor are not",
	async run({ t, cfg, host, Machine }) {
		const sh = { shell: "sh" };
		const m = await Machine.start(host, { disk: "g-jobs" });
		await m.ready();
		await m.type("echo a-$((40 + 2))", /a-42/, 60000);
		// A request from the program that stays: one line in, one line out.
		const jobs = async () => JSON.parse(await m.must(`echo j | ${cfg.machine.agent.path} serve`, sh)).jobs;
		const has = (list, name, why) => list.some((j) => j.name === name && (!why || j.why === why));
		const quiet = await jobs();
		t.ok("nobody works: the list is empty", quiet.length === 0, JSON.stringify(quiet));
		await m.type("sleep 500", /sleep 500/);
		await m.until("false", 1000, sh);
		let now = await jobs();
		t.ok("sleep in the terminal is a timer", has(now, "sleep", "timer") && now.length === 1, JSON.stringify(now));
		await m.port.write("\x03");
		await m.type("(while :; do :; done) & echo busy", /busy/);
		now = await jobs();
		t.ok("a loop in the background is running", now.some((j) => j.why === "running"), JSON.stringify(now));
		await m.type("kill %1; cat", /cat/);
		await m.until("false", 1000, sh);
		now = await jobs();
		t.ok("a program that waits for the terminal is not in the list", now.length === 0, JSON.stringify(now));
		await m.port.write("\x04");
		if (cfg.machine.checks.includes("systemd")) {
			await m.must("systemd-run -q --unit=g8-own sleep 600; systemd-run -q --unit=g8-net python3 -I -c 'import socket; s=socket.socket(); s.bind((\"127.0.0.1\",7801)); s.listen(); c=socket.create_connection((\"127.0.0.1\",7801)); a,_=s.accept(); a.recv(1)'");
			await m.until("false", 2500, sh);
			now = await jobs();
			t.ok("a service that the user added counts, also when it waits for a connection", has(now, "sleep", "timer") && has(now, "python3", "network"), JSON.stringify(now));
			await m.must("systemctl stop g8-own g8-net");
			now = await jobs();
			t.ok("the services of the image do not count", now.length === 0, JSON.stringify(now));
		}
		const at = performance.now();
		await jobs();
		t.info("one request with the start of the program", `${Math.round(performance.now() - at)} ms`);
		await m.kill();
	},
};
