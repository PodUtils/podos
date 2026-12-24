// SPDX-License-Identifier: 0BSD
// Check 16: many copies of one template. A race in the first seconds of a copy
// shows in some of them only.
export default {
	title: "copies: 20 machines from one template are quiet, whole, and have names at once",
	async run({ t, cfg, host, Machine }) {
		const g = await Machine.start(host, { disk: "copies" });
		await g.booted();
		await g.mustOp("template");
		await g.snapshot("copies");
		await host.makeDisk("copies-master", "copies");
		const n = cfg.copies ?? 20, bad = [], names = [], later = [], ready = [];
		for (let i = 0; i < n; i++) {
			await host.makeDisk("copies", "copies-master");
			const at = performance.now();
			const u = await Machine.start(host, { disk: "copies", restore: "copies" });
			const mac = `02:00:00:00:01:${(i + 16).toString(16)}`;
			// The journald of the template can remove its mark (guest-journal.service).
			if (i === 1) await u.must("rm -f /run/systemd/journal/flushed");
			const r = await u.op(`--mac ${mac} identity`);
			ready.push(Math.round(performance.now() - at));
			// The prompt is there now: the first name that a program asks for.
			const from = performance.now();
			const name = await u.until("getent ahostsv4 deb.debian.org >/dev/null", 20000);
			names.push(Math.round(performance.now() - from));
			await u.until("false", 2500);
			// The same command with another name when the start is over: the host
			// and the start of the program cost the same in both.
			const calm = performance.now();
			const second = await u.until("getent ahostsv4 security.debian.org >/dev/null", 20000);
			later.push(Math.round(performance.now() - calm));
			// journald starts again beside the login; on a slow host that is not done yet.
			await u.until(`test "$(ls /var/log/journal)" = "$(cat /etc/machine-id)"`, 10000);
			const s = await u.sh(`systemctl is-system-running; systemctl is-active systemd-networkd; ls /var/log/journal | wc -l; test "$(ls /var/log/journal)" = "$(cat /etc/machine-id)" && echo id; cat /sys/class/net/e*/address; ip -4 route | grep -c ^default; journalctl -b -p err --no-pager -q -o cat -t systemd | head -3`);
			const console_ = (await u.console()).replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\\\)|\x1b\[[0-9;?!]*[A-Za-z]/g, "");
			const noise = console_.split(/\r?\n/).filter((l) => /\[ *(OK|FAILED|DEPEND|TIME|INFO) *\]|systemd|Starting |Stopping /.test(l));
			if (!r.ok || !name || !second || s.out !== `running\nactive\n1\nid\n${mac}\n1` || noise.length) bad.push(`copy ${i + 1}: ${JSON.stringify(r)} name ${name}\n${s.out}\n${noise.join("\n")}\n${(await u.sh("cat /etc/machine-id; ls -R /var/log/journal; systemctl --failed --no-legend")).out}`);
			await u.kill();
		}
		const mid = (x) => [...x].sort((a, b) => a - b)[x.length >> 1];
		t.ok(`${n} copies: each is running with one journal, its own address, a route, and nothing on the console`, bad.length === 0, bad.join("\n"));
		t.info("from the start to the result of identity", `${mid(ready)} ms (${Math.min(...ready)} to ${Math.max(...ready)})`);
		t.info("from there to the first answered name, with the start of the program", `${mid(names)} ms (${Math.min(...names)} to ${Math.max(...names)})`);
		t.info("another name when the start is over", `${mid(later)} ms (${Math.min(...later)} to ${Math.max(...later)})`);
		// A race of the start costs a second or more (a lease, a restart of a service).
		t.ok("the first name comes less than 0.2 s later than a name in a quiet machine, and none 0.8 s later", mid(names) - mid(later) < 200 && Math.max(...names) - mid(later) < 800, `${names.join(" ")}; later ${later.join(" ")}`);
	},
};
