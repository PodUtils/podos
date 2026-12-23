// SPDX-License-Identifier: 0BSD
// General check 5: two machines from one template are two machines.
export default {
	title: "identity: two copies of a template differ, and the console comes after the new identity",
	async run({ t, host, Machine }) {
		const sh = { shell: "sh" };
		const g = await Machine.start(host, { disk: "g-copy" });
		await g.ready();
		await g.mustOp("template");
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
			seen.push({ host: r.host, name: await u.must("uname -n", sh), random: await u.must("od -An -tx1 -N16 /dev/urandom | tr -d ' '", sh), boot: await u.must("cat /proc/sys/kernel/random/boot_id", sh) });
			await u.kill();
		}
		t.ok("the result names the machine", seen.every((x) => x.host && x.host === x.name), JSON.stringify(seen));
		for (const k of ["host", "random", "boot"]) t.ok(`the copies differ: ${k}`, seen[0][k] !== seen[1][k], seen[0][k]);
	},
};
