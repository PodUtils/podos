// SPDX-License-Identifier: 0BSD
// General check 7: a machine with nobody at the keyboard writes nothing to its
// disk. A write makes the stored memory of the host old, and the next visit is
// a cold boot. Three machines wait at the same time: after a cold boot, after a
// restore, and a copy of a template.
export default {
	title: "quiet: after 30 s with nobody at the keyboard no byte goes to the disk",
	async run({ t, cfg, host, Machine }) {
		const sh = { shell: "sh" }, seconds = cfg.quiet ?? 600;
		// The sectors written and discarded of the disk with the changes.
		const count = async (m) => (await m.must("d=$(grep ' /data ' /proc/mounts | cut -d' ' -f1); read -r a b c e f g w i j k l m n x y </sys/class/block/${d#/dev/}/stat; echo $w ${x:-0}", sh)).split(" ").map(Number);
		const cold = await Machine.start(host, { disk: "g-quiet" });
		await cold.ready();
		await cold.type("echo a-$((40 + 2))", /a-42/, 60000);
		let b = await Machine.start(host, { disk: "g-quiet-2" });
		await b.ready();
		await b.type("echo a-$((40 + 2)) >b; cat b", /a-42/, 60000);
		// The work of the day must not come between.
		await b.until("false", 20000, sh);
		await b.mustOp("suspend");
		await b.snapshot("g-quiet-2");
		b = await Machine.start(host, { disk: "g-quiet-2", restore: "g-quiet-2" });
		await b.mustOp("resume");
		const g = await Machine.start(host, { disk: "g-quiet-3" });
		await g.ready();
		await g.mustOp("template");
		await g.snapshot("g-quiet-3");
		const c = await Machine.start(host, { disk: "g-quiet-3", restore: "g-quiet-3" });
		await c.mustOp("--mac 02:00:00:00:00:07 identity");
		const all = [["a cold boot", cold], ["a restore", b], ["a copy of the template", c]];
		await new Promise((r) => setTimeout(r, 30000));
		const from = await Promise.all(all.map(([, m]) => count(m)));
		// Steps, so that the report says when a write came.
		const seen = all.map(() => []);
		for (let at = 0; at < seconds;) {
			const step = Math.min(15, seconds - at);
			await new Promise((r) => setTimeout(r, step * 1000));
			at += step;
			for (const [i, [, m]] of all.entries()) {
				const now = await count(m), last = seen[i].at(-1)?.now ?? from[i];
				if (now[0] !== last[0] || now[1] !== last[1]) seen[i].push({ at, now, text: `${at} s: ${(now[0] - last[0]) * 512} bytes, ${(now[1] - last[1]) * 512} discarded` });
			}
		}
		for (const [i, [name, m]] of all.entries()) {
			t.ok(`${name}: nothing written in ${seconds} s`, seen[i].length === 0, `${seen[i].map((x) => x.text).join("; ")}\n${(await m.sh("journalctl --since=-15min --no-pager -o short-iso 2>/dev/null | tail -15; find /data /var /home -newermt '-14 minutes' -type f 2>/dev/null | head -20", sh)).out}`);
			await m.kill();
		}
	},
};
