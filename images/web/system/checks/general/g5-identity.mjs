// SPDX-License-Identifier: 0BSD
// General check 5: two machines from one template are two machines.
export default {
	title: "identity: two copies of a template differ, and the console comes after the new identity",
	async run({ t, cfg, host, Machine }) {
		const sh = { shell: "sh" };
		const g = await Machine.start(host, { disk: "g-copy" });
		await g.ready();
		// Faults on purpose: no copy may keep an id that is not its own, and say "ok".
		const id = await g.must("cat /etc/machine-id", sh), tool = cfg.machine.agent.path.replace(/[^/]*$/, "guest-identity");
		const early = await g.op("identity");
		t.ok("identity is a fault on a machine that is no copy of a template", !early.ok && early.faults[0]?.step === "identity" && (await g.must("cat /etc/machine-id", sh)) === id, JSON.stringify(early));
		await g.mustOp("template");
		// Where a system keeps them: systemd, or OpenRC with seedrng and syslogd.
		const [seed, seedFile, logs] = cfg.machine.checks.includes("systemd") ? ["/var/lib/systemd", "random-seed", "/var/log/journal"] : ["/var/lib/seedrng", "seed.credit", "/var/log"];
		const left = async (plant, undo) => {
			await g.must(plant, sh);
			const r = await g.sh(`${tool} blank`, sh);
			await g.must(undo, sh);
			return r.code === 1 && r.err.includes("not blank");
		};
		t.ok("a template with a machine id, a host name, a random seed, a host key or a journal is not blank", (await g.sh(`${tool} blank`, sh)).ok
			&& await left("echo 0123456789abcdef0123456789abcdef >/etc/machine-id", ": >/etc/machine-id")
			&& await left("cp /etc/hostname /run/h; echo lab >/etc/hostname", "cat /run/h >/etc/hostname; rm /run/h")
			&& await left(`mkdir -p ${seed}; echo x >${seed}/${seedFile}`, `rm ${seed}/${seedFile}`)
			&& await left("echo x >/etc/ssh/ssh_host_x_key", "rm /etc/ssh/ssh_host_x_key")
			&& await left(`mkdir ${logs}/x; echo x >${logs}/x/y`, `rm -r ${logs}/x`));
		await g.must("echo 0123456789abcdef0123456789abcdef >/etc/machine-id", sh);
		const kept = await g.op("identity");
		t.ok("identity is a fault when the template has a machine id", !kept.ok && kept.faults[0]?.step === "identity", JSON.stringify(kept));
		await g.must(": >/etc/machine-id", sh);
		const s = await g.snapshot("g-copy");
		t.info("the template", `${s.ms} ms, ${(s.bytes / 1048576).toFixed(1)} MiB encoded`);
		await host.makeDisk("g-master", "g-copy");
		const seen = [];
		for (let i = 0; i < 2; i++) {
			await host.makeDisk("g-copy", "g-master");
			const at = performance.now();
			const u = await Machine.start(host, { disk: "g-copy", restore: "g-copy" });
			const quiet = (await u.type("echo early-$((2 + 3))", /early-5/, 1500)) === null;
			const mac = `02:00:00:00:00:0${i + 1}`;
			const r = await u.mustOp(`--mac ${mac} identity`);
			const ms = Math.round(performance.now() - at);
			const shell = await u.type("echo late-$((2 + 3))", /late-5/, 60000);
			t.ok(`copy ${i + 1}: no shell before the operation identity, a shell after it`, quiet && shell !== null, `${quiet} ${(await u.console()).slice(-300)}`);
			t.ok(`copy ${i + 1}: the link has the address that the host gave, and the network works`, (await u.sh(`cat /sys/class/net/e*/address`, sh)).out === mac && await u.until("ip -4 route | grep -q '^default'", 30000, sh), (await u.sh("ip addr; ip route", sh)).out);
			if (i) t.info("the template to a ready machine (with 1.5 s for the test of the console)", `${ms} ms`);
			const again = await u.op("identity");
			t.ok(`copy ${i + 1}: a second call keeps the id that the first one made`, again.ok && again.host === r.host, JSON.stringify(again));
			seen.push({ id: await u.must("cat /etc/machine-id", sh), host: r.host, name: await u.must("uname -n", sh), random: await u.must("od -An -tx1 -N16 /dev/urandom | tr -d ' '", sh), boot: await u.must("cat /proc/sys/kernel/random/boot_id", sh) });
			await u.kill();
		}
		t.ok("the result names the machine", seen.every((x) => x.host && x.host === x.name), JSON.stringify(seen));
		for (const k of ["id", "host", "random", "boot"]) t.ok(`the copies differ: ${k}`, seen[0][k] !== seen[1][k], seen[0][k]);
	},
};
